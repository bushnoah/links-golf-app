-- Rounds, who's in them, and the live hole-by-hole scores.

create type round_status as enum ('scheduled', 'in_progress', 'completed', 'canceled');

create table public.rounds (
    id uuid primary key default gen_random_uuid(),
    course_id uuid not null references public.courses(id),
    league_id uuid, -- FK added in 0004_leagues.sql
    created_by uuid not null references public.profiles(id),
    tee_time timestamptz not null,
    status round_status not null default 'scheduled',
    game_formats text[] not null default '{stroke_play}',
    created_at timestamptz not null default now()
);

alter table public.rounds enable row level security;

create type participant_status as enum ('invited', 'confirmed', 'declined');

create table public.round_participants (
    id uuid primary key default gen_random_uuid(),
    round_id uuid not null references public.rounds(id) on delete cascade,
    profile_id uuid not null references public.profiles(id) on delete cascade,
    status participant_status not null default 'invited',
    course_handicap int,
    team_id text,
    unique (round_id, profile_id)
);

alter table public.round_participants enable row level security;

-- A round is visible to anyone who is (or was invited to be) a participant.
create policy "Participants can view their rounds"
    on public.rounds for select
    to authenticated
    using (
        exists (
            select 1 from public.round_participants rp
            where rp.round_id = rounds.id and rp.profile_id = auth.uid()
        )
    );

create policy "Any authenticated user can create a round"
    on public.rounds for insert
    to authenticated
    with check (auth.uid() = created_by);

create policy "The creator can update round details"
    on public.rounds for update
    to authenticated
    using (auth.uid() = created_by);

create policy "Participants can view round participant rows"
    on public.round_participants for select
    to authenticated
    using (
        exists (
            select 1 from public.round_participants rp2
            where rp2.round_id = round_participants.round_id and rp2.profile_id = auth.uid()
        )
    );

create policy "Round creator can add participants"
    on public.round_participants for insert
    to authenticated
    with check (
        exists (
            select 1 from public.rounds r
            where r.id = round_participants.round_id and r.created_by = auth.uid()
        )
    );

create policy "A participant can update their own invite status"
    on public.round_participants for update
    to authenticated
    using (auth.uid() = profile_id);

create index round_participants_round_idx on public.round_participants(round_id);
create index round_participants_profile_idx on public.round_participants(profile_id);


create table public.hole_scores (
    id uuid primary key default gen_random_uuid(),
    round_id uuid not null references public.rounds(id) on delete cascade,
    profile_id uuid not null references public.profiles(id) on delete cascade,
    hole_number int not null check (hole_number between 1 and 18),
    strokes int check (strokes is null or strokes > 0),
    putts int,
    fairway_hit boolean,
    green_in_regulation boolean,
    penalties int not null default 0,
    updated_at timestamptz not null default now(),
    unique (round_id, profile_id, hole_number)
);

alter table public.hole_scores enable row level security;

create policy "Round participants can view all scores in that round"
    on public.hole_scores for select
    to authenticated
    using (
        exists (
            select 1 from public.round_participants rp
            where rp.round_id = hole_scores.round_id and rp.profile_id = auth.uid()
        )
    );

-- Anyone in the round can enter *their own* scores. (Letting a marker enter
-- scores on someone else's behalf is a deliberate v2 feature — needs a
-- "scorer" concept — not included here.)
create policy "Players can enter their own scores"
    on public.hole_scores for insert
    to authenticated
    with check (auth.uid() = profile_id);

create policy "Players can update their own scores"
    on public.hole_scores for update
    to authenticated
    using (auth.uid() = profile_id);

create index hole_scores_round_idx on public.hole_scores(round_id);

-- Keep updated_at fresh on every score edit; this is also what the realtime
-- subscription in RoundService keys off of.
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

create trigger hole_scores_set_updated_at
    before update on public.hole_scores
    for each row execute function public.set_updated_at();

-- Enable Realtime on this table so ScorecardView's live subscription works.
alter publication supabase_realtime add table public.hole_scores;
