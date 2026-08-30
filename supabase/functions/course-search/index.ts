// Proxies course name search to GolfCourseAPI.com so the API key never ships
// in the iOS app. Client sends { q: "<query>" } (or ?q=<query> on the URL);
// this calls GolfCourseAPI's GET /v1/search server-side and returns a
// trimmed-down result list.
//
// GolfCourseAPI's real response shape (confirmed 2026-08-21 against the live
// API, not guessed from docs):
//
//   GET /v1/search?search_query=pebble%20beach
//   {
//     "courses": [
//       {
//         "id": "3j4b4ar8",
//         "club_name": "Pebble Beach Golf Links",
//         "course_name": "Pebble Beach Golf Links",
//         "location": { "address": "...", "city": "...", "state": "CA", "country": "United States" },
//         "tees": { "female": 7, "male": 8 },
//         "scorecard_url": "https://..."
//       }
//     ]
//   }
//
// Notably: no latitude/longitude anywhere in this payload. See migration
// 0008_course_provider_import.sql for how that's handled on the DB side.
import { corsHeaders, handleCors } from "../_shared/cors.ts";

const GOLF_COURSE_API_BASE = "https://api.golfcourseapi.com/v1";

interface GolfCourseApiSearchResult {
  id: string;
  club_name: string;
  course_name: string;
  location?: {
    address?: string;
    city?: string;
    state?: string;
    country?: string;
  };
}

interface GolfCourseApiSearchResponse {
  courses: GolfCourseApiSearchResult[];
}

Deno.serve(async (req) => {
  const corsResponse = handleCors(req);
  if (corsResponse) return corsResponse;

  try {
    const apiKey = Deno.env.get("GOLF_COURSE_API_KEY");
    if (!apiKey) {
      console.error("course-search: GOLF_COURSE_API_KEY secret is not set");
      return jsonResponse({ error: "Course search is not configured." }, 500);
    }

    const query = await extractQuery(req);
    if (!query || query.trim().length < 2) {
      return jsonResponse(
        { error: "Provide a search query of at least 2 characters." },
        400,
      );
    }

    const upstream = await fetch(
      `${GOLF_COURSE_API_BASE}/search?search_query=${encodeURIComponent(query.trim())}`,
      { headers: { Authorization: `Bearer ${apiKey}` } },
    );

    if (!upstream.ok) {
      const body = await upstream.text();
      console.error(`course-search: GolfCourseAPI ${upstream.status}: ${body}`);
      return jsonResponse(
        { error: "Course search provider returned an error." },
        upstream.status === 429 ? 429 : 502,
      );
    }

    const data = (await upstream.json()) as GolfCourseApiSearchResponse;

    const results = (data.courses ?? []).map((course) => ({
      external_id: course.id,
      external_source: "golfcourseapi",
      club_name: course.club_name,
      course_name: course.course_name,
      city: course.location?.city ?? null,
      state: course.location?.state ?? null,
      country: course.location?.country ?? null,
    }));

    return jsonResponse({ results });
  } catch (error) {
    console.error("course-search: unhandled error", error);
    return jsonResponse({ error: "Unexpected error during course search." }, 500);
  }
});

async function extractQuery(req: Request): Promise<string | null> {
  const url = new URL(req.url);
  const fromQueryString = url.searchParams.get("q");
  if (fromQueryString) return fromQueryString;

  if (req.method === "POST") {
    try {
      const body = await req.json();
      if (typeof body?.q === "string") return body.q;
    } catch {
      // no/invalid JSON body — fall through to null
    }
  }
  return null;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
