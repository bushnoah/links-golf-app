-- Courses and their hole-by-hole GPS data.
--
-- See Links/Services/CourseService.swift for the note on where real,
-- worldwide course coverage comes from (a licensed course-data API) — this
-- schema is provider-agnostic, it just needs someone to write an importer
-- that upserts rows here.

create table public.courses (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    city text,
    state text,
    country text,
    latitude double precision not null,
    longitude double precision not null,
    data_source text not null default 'manual', -- 'seed' | 'manual' | 'provider:<name>'
    created_at timestamptz not null default now()
);

alter table public.courses enable row level security;

create policy "Courses are viewable by any authenticated user"
    on public.courses for select
    to authenticated
    using (true);

-- Deliberately no insert/update policy for regular users yet — course data
-- entry should go through a service-role import script, not client writes,
-- until there's real moderation. Add one later if you want user-submitted
-- courses.

alter table public.profiles
    add constraint profiles_home_course_fkey
    foreign key (home_course_id) references public.courses(id) on delete set null;


create table public.course_holes (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.courses(id) on delete cascade,
    number int not null check (number between 1 and 18),
    par int not null check (par between 3 and 6),
    handicap_rank int check (handicap_rank between 1 and 18),
    yardage_back int,
    yardage_middle int,
    yardage_forward int,
    tee_latitude double precision,
    tee_longitude double precision,
    green_front_latitude double precision,
    green_front_longitude double precision,
    green_center_latitude double precision,
    green_center_longitude double precision,
    green_back_latitude double precision,
    green_back_longitude double precision,
    unique (course_id, number)
);

alter table public.course_holes enable row level security;

create policy "Course holes are viewable by any authenticated user"
    on public.course_holes for select
    to authenticated
    using (true);

create index course_holes_course_idx on public.course_holes(course_id);


-- Simple bounding-box + haversine "nearby courses" RPC so the client doesn't
-- have to download every course to find nearby ones. Good enough at the
-- scale of a seed/manually-curated course table; if you import a full
-- national+ course database, swap this for PostGIS (`earthdistance` or
-- `postgis` extension) for a real spatial index.
create or replace function public.nearby_courses(lat double precision, long double precision, radius_meters double precision default 40000)
returns setof public.courses
language sql
stable
as $$
    select *
    from public.courses c
    where (
        6371000 * acos(
            least(1.0, greatest(-1.0,
                cos(radians(lat)) * cos(radians(c.latitude)) * cos(radians(c.longitude) - radians(long))
                + sin(radians(lat)) * sin(radians(c.latitude))
            ))
        )
    ) <= radius_meters
    order by (
        6371000 * acos(
            least(1.0, greatest(-1.0,
                cos(radians(lat)) * cos(radians(c.latitude)) * cos(radians(c.longitude) - radians(long))
                + sin(radians(lat)) * sin(radians(c.latitude))
            ))
        )
    ) asc;
$$;
