// Given a GolfCourseAPI course id (as returned by course-search), fetches
// full course detail and upserts it into public.courses/public.course_holes
// using the service-role key (bypasses RLS — there's deliberately no client
// insert policy on these tables, see migration 0002_courses.sql). Returns
// the resulting `courses` row so the client can immediately use it (e.g. to
// create a round against it) without a second round trip.
//
// GolfCourseAPI's real /v1/courses/{id} response shape (confirmed
// 2026-08-21 against the live API):
//
//   {
//     "course": {
//       "id": "3j4b4ar8",
//       "club_name": "...", "course_name": "...",
//       "location": { "address", "city", "state", "country" },  // no lat/long
//       "tees": {
//         "male":   [ { tee_name, course_rating, slope_rating, total_yards,
//                       par_total, number_of_holes,
//                       holes: [ { par, yardage, handicap }, ... 18 ] }, ... ],
//         "female": [ ...same shape... ]
//       },
//       "scorecard_url": "..."
//     }
//   }
//
// Simplifications (deliberate, documented here rather than silently baked
// in):
//
// 1. No coordinates. This API doesn't return lat/long at all — see
//    migration 0008_course_provider_import.sql for how the schema handles
//    that (nullable lat/long; such courses just don't show up in
//    "nearby courses" until someone geocodes them).
//
// 2. One par/handicap-rank per hole, not per tee. Different tees at the same
//    course can play a hole at a different par (e.g. a forward tee playing
//    a long par 5 as a par 4) — GolfCourseAPI models that by giving every
//    tee its own full 18-hole `holes` array. public.course_holes has a
//    single par/handicap_rank per hole number (see 0007_handicap_ratings.sql
//    for the same one-rating-per-course simplification already accepted for
//    course_rating/slope_rating/par). This importer takes those from
//    whichever tee it picks as "middle" below.
//
// 3. Which tee is "back/middle/forward". This app's schema has three
//    yardage columns per hole (yardage_back/middle/forward) but the API
//    gives N named tees (Blue, Gold, White, ... ), not three. We prefer the
//    `male` tee set (falling back to `female` if a course has no male
//    tees), sort those tees by total_yards descending, and take the
//    longest/median/shortest as back/middle/forward. This is a reasonable
//    default, not a source of truth for which tee a given player actually
//    plays — same spirit as 0007's "primary tee set" simplification.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { corsHeaders, handleCors } from "../_shared/cors.ts";

const GOLF_COURSE_API_BASE = "https://api.golfcourseapi.com/v1";

interface GolfCourseApiHole {
  par: number;
  yardage: number | null;
  handicap: number | null;
}

interface GolfCourseApiTee {
  tee_name: string;
  course_rating: number | null;
  slope_rating: number | null;
  total_yards: number | null;
  par_total: number | null;
  number_of_holes: number;
  holes: GolfCourseApiHole[];
}

interface GolfCourseApiCourseDetail {
  id: string;
  club_name?: string;
  course_name?: string;
  location?: {
    address?: string;
    city?: string;
    state?: string;
    country?: string;
  };
  tees?: {
    male?: GolfCourseApiTee[];
    female?: GolfCourseApiTee[];
  };
}

Deno.serve(async (req) => {
  const corsResponse = handleCors(req);
  if (corsResponse) return corsResponse;

  try {
    const apiKey = Deno.env.get("GOLF_COURSE_API_KEY");
    if (!apiKey) {
      console.error("course-import: GOLF_COURSE_API_KEY secret is not set");
      return jsonResponse({ error: "Course import is not configured." }, 500);
    }

    let externalId: string | undefined;
    try {
      const body = await req.json();
      externalId = typeof body?.external_id === "string" ? body.external_id : undefined;
    } catch {
      // no/invalid JSON body
    }
    if (!externalId) {
      return jsonResponse({ error: "external_id is required." }, 400);
    }

    const upstream = await fetch(
      `${GOLF_COURSE_API_BASE}/courses/${encodeURIComponent(externalId)}`,
      { headers: { Authorization: `Bearer ${apiKey}` } },
    );

    if (!upstream.ok) {
      const body = await upstream.text();
      console.error(`course-import: GolfCourseAPI ${upstream.status}: ${body}`);
      return jsonResponse(
        { error: "Course provider returned an error." },
        upstream.status === 429 ? 429 : 502,
      );
    }

    const { course } = (await upstream.json()) as {
      course: GolfCourseApiCourseDetail;
    };

    const teeSet = course.tees?.male?.length
      ? course.tees.male
      : course.tees?.female;
    if (!teeSet || teeSet.length === 0) {
      return jsonResponse(
        { error: "This course has no tee/hole data available to import." },
        422,
      );
    }

    const sortedByLength = [...teeSet].sort(
      (a, b) => (b.total_yards ?? 0) - (a.total_yards ?? 0),
    );
    const back = sortedByLength[0];
    const forward = sortedByLength[sortedByLength.length - 1];
    const middle = sortedByLength[Math.floor((sortedByLength.length - 1) / 2)];

    const name = course.club_name || course.course_name || "Unknown course";
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const { data: courseRow, error: courseError } = await supabase
      .from("courses")
      .upsert(
        {
          name,
          city: course.location?.city ?? null,
          state: course.location?.state ?? null,
          country: course.location?.country ?? null,
          latitude: null,
          longitude: null,
          data_source: "provider:golfcourseapi",
          external_source: "golfcourseapi",
          external_id: externalId,
          course_rating: middle.course_rating,
          slope_rating: middle.slope_rating ?? 113,
          par: middle.par_total ?? 72,
        },
        { onConflict: "external_source,external_id" },
      )
      .select()
      .single();

    if (courseError || !courseRow) {
      console.error("course-import: courses upsert failed", courseError);
      return jsonResponse({ error: "Failed to save course." }, 500);
    }

    const holeCount = Math.min(
      18,
      middle.holes?.length ?? 0,
      back.holes?.length ?? 0,
      forward.holes?.length ?? 0,
    );
    const holeRows = Array.from({ length: holeCount }, (_, i) => ({
      course_id: courseRow.id,
      number: i + 1,
      par: middle.holes[i].par,
      handicap_rank: middle.holes[i].handicap ?? null,
      yardage_back: back.holes[i]?.yardage ?? null,
      yardage_middle: middle.holes[i]?.yardage ?? null,
      yardage_forward: forward.holes[i]?.yardage ?? null,
    }));

    if (holeRows.length > 0) {
      const { error: holesError } = await supabase
        .from("course_holes")
        .upsert(holeRows, { onConflict: "course_id,number" });

      if (holesError) {
        console.error("course-import: course_holes upsert failed", holesError);
        return jsonResponse(
          { error: "Course was saved but hole data failed to import." },
          500,
        );
      }
    }

    return jsonResponse({ course: courseRow });
  } catch (error) {
    console.error("course-import: unhandled error", error);
    return jsonResponse({ error: "Unexpected error during course import." }, 500);
  }
});

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
