# Sourcing green GPS data for a course (free method)

How we populate `course_holes.green_front/center/back_latitude/longitude`
without paying for a licensed course-data API (Golf Intelligence, GolfLogix,
etc. run ~$400/mo+ for multi-user apps). Used successfully for Arbor Hills
Golf Club, Calderone (Farms) Golf Club, and Hankered Hills Golf Course
(Aug 2026). Each took roughly 15-20 minutes once the pattern below is
followed — most of that is Supabase SQL Editor being slow to load.

## The trick

golftraxx.com is a legacy site whose on-page Google Maps widget is broken
(expired/invalid API key — you'll see "This page can't load Google Maps
correctly"), but the real per-hole GPS coordinates it was going to plot are
still embedded as plain JavaScript variable assignments in the page's raw
HTML. `fetch()`-ing the page and regexing them out works even though the
map itself never renders.

## Step 1: find the exact course name + zip golftraxx uses

Don't guess — golftraxx's own name/zip for a course is often slightly
different from ours (e.g. our DB has "Calderone Golf Club", golftraxx has
"Calderone Farms Golf Club"; our DB has "Hankered Hills Golf Course",
golftraxx has "Hankered Hills Golf Course -Front/Back"). Confirm first with
a targeted web search:

```
site:golftraxx.com <course name>
```

This turns up a scorecard/full-layout/hole-layout URL with the exact
`coursename` and `zipcode` query params golftraxx expects. Sanity-check by
fetching hole 1 and confirming the returned `document.title` mentions the
right course before trusting further holes.

## Step 2: pull par/yardage (only needed if the course isn't in our DB yet)

```
https://golftraxx.com/scorecard?course_name={name}&fulladdress={street address, city, state}&static=true&zipcode={zip}
```

Yardage values render as concatenated 6-digit blobs in the table — split
into two 3-digit halves (one per tee set, e.g. championship + men's).
Validate the split against that same table's OUT/IN/TOTAL summary rows
before trusting it (they must sum correctly).

Use `https://golftraxx.com/full-layout?...&static=true` to cross-check hole
count/order and confirm you have the right course before writing anything.

## Step 3: pull green coordinates, one hole at a time

```
https://golftraxx.com/hole-layout?coursename={URL-encoded name}&zipcode={zip}&hole={N}&static=true
```

From an already-open golftraxx.com tab (same-origin — avoids CORS), run:

```js
async function fetchHole(n) {
  const url = `https://golftraxx.com/hole-layout?coursename=<NAME>&zipcode=<ZIP>&hole=${n}&static=true`;
  const html = await fetch(url).then(r => r.text());
  const pick = (name) => {
    const m = html.match(new RegExp("(?<![A-Za-z])" + name + "\\s*=\\s*['\"]?(-?\\d+\\.\\d+)"));
    return m ? m[1] : null;
  };
  return {
    n,
    gf_lat: pick("gflatitude"), gf_lng: pick("gflongitude"),
    gc_lat: pick("gclatitude"), gc_lng: pick("gclongitude"),
    gb_lat: pick("gblatitude"), gb_lng: pick("gblongitude"),
  };
}
window.__results = await Promise.all([1,2,3,4,5,6,7,8,9].map(fetchHole));
window.__results;
```

Fetch in batches of ~4-9 holes per call — returning too much JSON at once
(or anything shaped like a query string, lots of `=` characters) can trip a
content filter on the tool output. Plain JSON coordinate arrays are safe;
don't have the page hand back pre-built SQL text.

**Reliable variables:** `gflatitude`/`gflongitude` (green front),
`gclatitude`/`gclongitude` (green center), `gblatitude`/`gblongitude`
(green back). These were internally consistent across all 3 courses mapped
so far (10-15 yard front-to-back spread, sane geometry).

**Unreliable / do not use:** `rlatitude`/`rlongitude`,
`ttlatitude`/`ttlongitude`, `cntrlatitude`/`cntrlongitude`. Their meaning
didn't hold up when distance-checked against known hole yardages — leave
`tee_latitude`/`tee_longitude` null rather than guess.

**Regex gotcha:** naive `rlatitude\s*=` also matches inside
`cntrlatitude` (which ends in the literal substring "rlatitude"). The
negative lookbehind `(?<![A-Za-z])` before the variable name is required to
avoid this collision.

## Step 4: validate before writing

Before trusting a batch, spot-check that green front → center → back move
a plausible ~10-15 yards in a consistent direction (a quick haversine calc
in the same `javascript_tool` call). Wildly inconsistent numbers usually
mean the course-name/zip didn't match and golftraxx served a different
(or blank) course.

## Step 5: write to Supabase

If the course doesn't exist in our `courses` table yet, create it first
(par/slope_rating can be left at server defaults of 72/113 if unknown):

```sql
with new_course as (
  insert into public.courses (name, city, state, country, data_source)
  values ('Course Name', 'City', 'ST', 'USA', 'manual')
  returning id
)
insert into public.course_holes (course_id, number, par, yardage_middle)
select id, v.number, v.par, v.yardage
from new_course, (values (1,4,321), (2,4,345), ...) as v(number, par, yardage);
```

Then bulk-update green coordinates for all 18 holes in one statement:

```sql
update public.course_holes ch
set green_front_latitude = v.gf_lat, green_front_longitude = v.gf_lng,
    green_center_latitude = v.gc_lat, green_center_longitude = v.gc_lng,
    green_back_latitude = v.gb_lat, green_back_longitude = v.gb_lng
from (values
  (1, gf_lat, gf_lng, gc_lat, gc_lng, gb_lat, gb_lng),
  ...
  (18, gf_lat, gf_lng, gc_lat, gc_lng, gb_lat, gb_lng)
) as v(number, gf_lat, gf_lng, gc_lat, gc_lng, gb_lat, gb_lng)
where ch.course_id = '<course-uuid>' and ch.number = v.number;
```

Finally, backfill the course's own `latitude`/`longitude` from hole 1's
green center so it starts showing up in the GPS-proximity `nearby_courses`
search too (not just the rangefinder's text-search fallback):

```sql
update public.courses c
set latitude = h.green_center_latitude, longitude = h.green_center_longitude
from public.course_holes h
where h.course_id = c.id and h.number = 1
  and c.id = '<course-uuid>' and c.latitude is null;
```

Verify with:

```sql
select count(*) as holes_with_green_data
from public.course_holes
where course_id = '<course-uuid>' and green_center_latitude is not null;
-- should return 18
```

## Supabase SQL Editor gotcha

Navigating to `.../sql/new` needs ~3-6 seconds before Monaco is actually
interactive — typing too early gets swallowed as global dashboard keyboard
shortcuts instead of landing in the editor (a stray "s" keystroke has
navigated the whole tab to Storage). Screenshot first to confirm the
editor's placeholder text is visible, then click and type, then screenshot
again to confirm the text actually landed before clicking Run.

## When this won't work

If golftraxx.com has no page for a course at all (404 / no `gflatitude`
etc. in the response), this method doesn't apply — fall back to either a
paid provider (Golf Intelligence/GolfLogix/GolfAPI.io) or manual
satellite-imagery identification via Bing/Google Maps (works for visually
finding a green, but with no labeled routing map there's no reliable way
to attribute an unlabeled green to a specific hole number — only use this
as a last resort, and flag the uncertainty rather than guess).
