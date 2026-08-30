-- A couple of real, public courses with hand-entered hole coordinates, so the
-- rangefinder and scorecard have something real to test against before you
-- wire up a licensed course-data provider (see CourseService.swift).
--
-- Coordinates here are approximate (course centroid for the course row, and
-- roughly-placed tee/green points per hole) — good enough for testing
-- distance math and map rendering, NOT survey-accurate. Replace with real
-- provider data before shipping.
--
-- Run with: psql "$DATABASE_URL" -f supabase/seed/seed_courses.sql
-- (or paste into the Supabase SQL editor)

-- course_rating/slope_rating/par (from migration 0007) are real, publicly
-- published numbers for a single representative men's tee set at each
-- course (Presidio: middle tees; Chambers Bay: Navy tees) -- see
-- 0007_handicap_ratings.sql for sourcing notes and the multi-tee caveat.
insert into public.courses (id, name, city, state, country, latitude, longitude, data_source, course_rating, slope_rating, par)
values
    ('00000000-0000-0000-0000-000000000001', 'Presidio Golf Course', 'San Francisco', 'CA', 'USA', 37.7859, -122.4602, 'seed', 70.8, 132, 72),
    ('00000000-0000-0000-0000-000000000002', 'Chambers Bay', 'University Place', 'WA', 'USA', 47.2029, -122.5726, 'seed', 74.3, 139, 72)
on conflict (id) do nothing;

-- Presidio, holes 1-3 only (fill in the rest the same way, or swap this
-- whole file out once you import real provider data).
insert into public.course_holes
    (course_id, number, par, handicap_rank, yardage_middle, tee_latitude, tee_longitude, green_center_latitude, green_center_longitude)
values
    ('00000000-0000-0000-0000-000000000001', 1, 5, 7, 490, 37.7862, -122.4599, 37.7849, -122.4589),
    ('00000000-0000-0000-0000-000000000001', 2, 4, 3, 355, 37.7847, -122.4587, 37.7838, -122.4578),
    ('00000000-0000-0000-0000-000000000001', 3, 3, 15, 165, 37.7836, -122.4576, 37.7833, -122.4569)
on conflict (course_id, number) do nothing;
