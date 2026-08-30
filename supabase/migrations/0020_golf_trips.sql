-- Golf trips: a short, planned getaway with a fixed group and a lineup of
-- courses (each possibly a different hole count — front 9 one day, full 18
-- the next), where every round played contributes points toward one combined
-- leaderboard for the whole weekend.
--
-- Deliberately modeled as a sibling of leagues (own table, own invite code,
-- own membership) rather than folding into `leagues` — a trip has real extra
-- shape a season-long league doesn't (a planned itinerary of courses/dates
-- upfront, a fixed short date range) and, more importantly, the two need
-- *different* standings math: league_standings (0004_leagues.sql) only
-- understands one thing, gross strokes in a stroke-play round. A trip's
-- leaderboard has to combine whatever mix of GameFormats each day actually
-- used (Wolf Saturday, skins Sunday, ...) into one ranking, which isn't
-- expressible as a single SQL view the way league_standings is — see
-- TripService.computeLeaderboard, which does this client-side using
-- GameEngine's per-format PlayerGameStanding.rank (added alongside this
-- migration specifically to make that possible).

create table public.trips (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    owner_id uuid not null references public.profiles(id),
    invite_code text not null unique,
    start_date date not null,
    end_date date not null,
    created_at timestamptz not null default now()
);

alter table public.trips enable row level security;

create table public.trip_members (
    id uuid primary key default gen_random_uuid(),
    trip_id uuid not null references public.trips(id) on delete cascade,
    profile_id uuid not null references public.profiles(id) on delete cascade,
    joined_at timestamptz not null default now(),
    unique (trip_id, profile_id)
);

alter table public.trip_members enable row level security;

-- Trip-scoped guests (no Links account) — kept at the trip level, not the
-- round level like round_guests, specifically so the SAME guest identity
-- (by id) can be reused across every round of the trip. A round-scoped
-- guest gets a fresh id every time it's added to a new round, which would
-- silently fragment one person's weekend into several unrelated leaderboard
-- entries -- see TripService's guest-handling notes for how a trip guest's
-- name gets threaded through into each round's own round_guests row.
create table public.trip_guests (
    id uuid primary key default gen_random_uuid(),
    trip_id uuid not null references public.trips(id) on delete cascade,
    display_name text not null,
    added_by uuid not null references public.profiles(id),
    created_at timestamptz not null default now()
);

alter table public.trip_guests enable row level security;

-- The planned itinerary: which course each day of the trip, and how many
-- holes that day is meant to be (9 or 18 -- a trip might play a full course
-- one day and a quick nine the next). This is planning intent only, shown in
-- the trip's itinerary UI -- it doesn't constrain the actual Round created
-- from it; GameEngine already scores however many holes actually get
-- entered, so a "9 hole" day is just a round nobody enters holes 10-18 for.
create table public.trip_courses (
    id uuid primary key default gen_random_uuid(),
    trip_id uuid not null references public.trips(id) on delete cascade,
    course_id uuid not null references public.courses(id),
    play_date date not null,
    holes_to_play int not null default 18 check (holes_to_play in (9, 18)),
    order_index int not null default 0,
    created_at timestamptz not null default now()
);

alter table public.trip_courses enable row level security;

-- Links a round to the trip it belongs to, mirroring rounds.league_id
-- exactly (0004_leagues.sql) -- a trip's rounds are ordinary rounds in every
-- other respect (scoring, participants, guests, live sync all just work),
-- this is the only thing that ties one back to its trip.
alter table public.rounds
    add column trip_id uuid references public.trips(id) on delete set null;


-- Policies -- same shape as leagues/league_members throughout.

create policy "Members can view their trips"
    on public.trips for select
    to authenticated
    using (
        exists (
            select 1 from public.trip_members tm
            where tm.trip_id = trips.id and tm.profile_id = auth.uid()
        )
    );

create policy "Any authenticated user can create a trip"
    on public.trips for insert
    to authenticated
    with check (auth.uid() = owner_id);

create policy "Owner can update the trip"
    on public.trips for update
    to authenticated
    using (auth.uid() = owner_id);

create policy "Members can view membership rows for their trips"
    on public.trip_members for select
    to authenticated
    using (
        exists (
            select 1 from public.trip_members tm2
            where tm2.trip_id = trip_members.trip_id and tm2.profile_id = auth.uid()
        )
    );

create policy "A user can add themselves as a trip member (join)"
    on public.trip_members for insert
    to authenticated
    with check (auth.uid() = profile_id);

create policy "Members can view guests on their trips"
    on public.trip_guests for select
    to authenticated
    using (
        exists (
            select 1 from public.trip_members tm
            where tm.trip_id = trip_guests.trip_id and tm.profile_id = auth.uid()
        )
    );

-- Any trip member can add a guest (not owner-only) -- unlike round_guests'
-- scorekeeper-only restriction, adding a name to the trip roster up front
-- isn't itself a scoring action, so there's no equivalent reason to gate it.
-- Whoever ends up scorekeeping a given round is still the only one who can
-- actually enter that guest's scores, per round_guests' own policy.
create policy "Trip members can add guests to their trip"
    on public.trip_guests for insert
    to authenticated
    with check (
        exists (
            select 1 from public.trip_members tm
            where tm.trip_id = trip_guests.trip_id and tm.profile_id = auth.uid()
        )
    );

create policy "Members can view their trip's itinerary"
    on public.trip_courses for select
    to authenticated
    using (
        exists (
            select 1 from public.trip_members tm
            where tm.trip_id = trip_courses.trip_id and tm.profile_id = auth.uid()
        )
    );

-- Itinerary planning (add/remove a day's course) is an owner action, same as
-- updating the trip itself -- keeps "who's allowed to change the plan"
-- unambiguous for a group trip rather than open to any member.
create policy "Trip owner can plan the itinerary"
    on public.trip_courses for insert
    to authenticated
    with check (
        exists (
            select 1 from public.trips t
            where t.id = trip_courses.trip_id and t.owner_id = auth.uid()
        )
    );

create policy "Trip owner can remove a planned day"
    on public.trip_courses for delete
    to authenticated
    using (
        exists (
            select 1 from public.trips t
            where t.id = trip_courses.trip_id and t.owner_id = auth.uid()
        )
    );

create policy "Trip members can view rounds tied to their trip"
    on public.rounds for select
    to authenticated
    using (
        trip_id is not null and exists (
            select 1 from public.trip_members tm
            where tm.trip_id = rounds.trip_id and tm.profile_id = auth.uid()
        )
    );

create index trip_members_trip_idx on public.trip_members(trip_id);
create index trip_members_profile_idx on public.trip_members(profile_id);
create index trip_guests_trip_idx on public.trip_guests(trip_id);
create index trip_courses_trip_idx on public.trip_courses(trip_id);
create index rounds_trip_idx on public.rounds(trip_id) where trip_id is not null;
