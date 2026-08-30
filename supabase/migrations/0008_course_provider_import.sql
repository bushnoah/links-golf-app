-- Supports on-demand course import from a licensed course-data API
-- (GolfCourseAPI.com) instead of a bulk data load — see the
-- `course-search`/`course-import` Edge Functions under supabase/functions/
-- and CourseService.swift's searchCourses/importCourse.
--
-- Two changes:
--
-- 1. latitude/longitude become nullable. GolfCourseAPI (the free tier this
--    app integrates first) returns an address string (street/city/state/
--    country) but no coordinates for a course — geocoding that address is a
--    separate concern (a geocoding API call, or a paid GolfCourseAPI tier)
--    that's out of scope for this pass. Rows imported this way simply have
--    NULL lat/long until someone backfills them.
--
--    This does *not* silently break existing features: `nearby_courses`
--    (0002_courses.sql) computes a haversine distance from c.latitude/
--    c.longitude — when those are NULL the arithmetic evaluates to NULL,
--    the `<= radius_meters` filter is UNKNOWN, and Postgres excludes the
--    row from a WHERE clause on an UNKNOWN result. So courses with no
--    coordinates yet are automatically left out of "nearby" results rather
--    than erroring or showing up at a bogus location — they're still
--    reachable via search, and via the rangefinder once someone adds
--    coordinates by hand.
--
-- 2. external_source/external_id let an importer dedupe re-imports of the
--    same provider course (a user searches for a course already imported by
--    someone else) instead of creating duplicate rows every time it's
--    selected.
alter table public.courses
    alter column latitude drop not null,
    alter column longitude drop not null;

alter table public.courses
    add column external_source text,
    add column external_id text;

comment on column public.courses.external_source is
    'Which course-data provider this row was imported from (e.g. ''golfcourseapi''), or NULL for hand-seeded/manual rows.';
comment on column public.courses.external_id is
    'That provider''s own id for this course. Combined with external_source to dedupe re-imports.';

-- A plain (non-partial) unique constraint is deliberate, not an oversight:
-- Postgres never considers a NULL equal to another NULL for uniqueness
-- purposes, so hand-seeded/manual rows (external_source/external_id both
-- NULL) never collide with each other here even though there are many of
-- them. It only enforces uniqueness once both columns are set — i.e.
-- exactly the "don't re-import the same provider course twice" case this
-- exists for. A partial index would additionally need a matching `WHERE`
-- clause on every upsert's `ON CONFLICT` target, which PostgREST/
-- supabase-js's upsert(onConflict:) helper (used by course-import) doesn't
-- support.
alter table public.courses
    add constraint courses_external_source_id_key unique (external_source, external_id);
