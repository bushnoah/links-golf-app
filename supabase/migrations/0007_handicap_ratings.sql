-- Adds Course Rating / Slope Rating / par to courses so HandicapService can
-- compute WHS-style score differentials. See
-- Links/Services/HandicapService.swift for the calculation itself and the
-- simplifications it deliberately makes.
--
-- All three columns are defaulted so existing seeded/imported courses keep
-- working without a data backfill:
--   - par defaults to 72, the overwhelmingly common value.
--   - slope_rating defaults to 113 -- WHS's defined "standard" slope, which
--     makes the differential formula degenerate to just (gross score -
--     course rating), a reasonable neutral fallback.
--   - course_rating has no sensible universal default, so it's left NULL.
--     HandicapService treats NULL as "this course isn't rated yet" and
--     simply excludes rounds played there from a player's differential
--     calculation, rather than computing a bogus one.
--
-- Simplification: one rating/slope/par per course, not per tee set. A real
-- course publishes different ratings for each tee (back/middle/forward);
-- modeling that properly would need a `course_tees` table keyed by
-- course_id + tee name, with round_participants (or rounds) recording which
-- tee was played. Out of scope for this pass -- see README "What's not
-- built yet".

alter table public.courses
    add column course_rating numeric(4,1),
    add column slope_rating int not null default 113 check (slope_rating between 55 and 155),
    add column par int not null default 72 check (par between 27 and 90);

comment on column public.courses.course_rating is
    'WHS Course Rating for this course''s primary/default tee set. NULL = not yet rated -- rounds here are excluded from handicap differential calculations.';
comment on column public.courses.slope_rating is
    'WHS Slope Rating, 55-155 (113 = "standard"). Defaults to 113 (neutral) until a real rating is set.';
comment on column public.courses.par is
    'Total 18-hole par for the primary/default tee set. Defaults to 72.';

-- Real, publicly published ratings for the two hand-seeded demo courses
-- (see supabase/seed/seed_courses.sql), so they're usable for handicap
-- calculations out of the box. Picked from a single representative men's
-- tee set since we don't model multiple tees yet -- see comment above.
-- Source: publicly published scorecards, current as of August 2026. This
-- UPDATE is a no-op on a fresh database (seed hasn't run yet at migration
-- time) -- seed_courses.sql sets the same values directly on insert for
-- that case.
update public.courses set course_rating = 70.8, slope_rating = 132, par = 72
    where id = '00000000-0000-0000-0000-000000000001'; -- Presidio Golf Course, middle (men's) tees

update public.courses set course_rating = 74.3, slope_rating = 139, par = 72
    where id = '00000000-0000-0000-0000-000000000002'; -- Chambers Bay, Navy (men's) tees
