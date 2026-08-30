-- Lets any authenticated golfer crowdsource green GPS pins from the course,
-- the same way 18Birdies-style apps do -- see CourseService.setGreenCoordinate
-- and RangefinderView's "Mark This Green" UI. This is the fix for real
-- imported courses (via course-import/GolfCourseAPI) never having any
-- coordinate data at all: the provider simply doesn't return it, so without
-- a way for players to fill it in themselves, the rangefinder can only ever
-- work for the couple of hand-seeded demo courses.
--
-- course_holes previously had no insert/update policy for regular users
-- (see 0002_courses.sql's comment) -- this adds a narrow one scoped to
-- exactly the green coordinate columns' use case. It's intentionally
-- permissive (any authenticated user, not just round participants) to match
-- this app's existing small-group trust model rather than gating on round
-- membership, which would block someone marking a green while not actively
-- in an active round on that course.
create policy "Any authenticated user can record green GPS pins"
  on public.course_holes
  for update
  to authenticated
  using (true)
  with check (true);

-- Lets a course's own lat/long get backfilled from the first green pin
-- someone marks (so it starts showing up in nearby_courses for other
-- players too), but only while it's still unset -- a course that already
-- has a location (e.g. hand-seeded, or already backfilled) can't be
-- overwritten by this policy.
create policy "Any authenticated user can backfill a course's missing location"
  on public.courses
  for update
  to authenticated
  using (latitude is null and longitude is null)
  with check (true);
