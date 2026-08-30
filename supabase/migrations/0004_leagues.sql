-- Leagues: persistent groups that track standings across many rounds over a season.

create type league_points_format as enum ('stroke_play_points', 'match_play', 'aggregate_strokes');

create table public.leagues (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    owner_id uuid not null references public.profiles(id),
    points_format league_points_format not null default 'stroke_play_points',
    is_private boolean not null default true,
    invite_code text not null unique,
    season_start timestamptz not null default now(),
    season_end timestamptz,
    created_at timestamptz not null default now()
);

alter table public.leagues enable row level security;

create table public.league_members (
    id uuid primary key default gen_random_uuid(),
    league_id uuid not null references public.leagues(id) on delete cascade,
    profile_id uuid not null references public.profiles(id) on delete cascade,
    joined_at timestamptz not null default now(),
    unique (league_id, profile_id)
);

alter table public.league_members enable row level security;

create policy "Members can view their leagues"
    on public.leagues for select
    to authenticated
    using (
        exists (
            select 1 from public.league_members lm
            where lm.league_id = leagues.id and lm.profile_id = auth.uid()
        )
    );

create policy "Any authenticated user can create a league"
    on public.leagues for insert
    to authenticated
    with check (auth.uid() = owner_id);

create policy "Owner can update the league"
    on public.leagues for update
    to authenticated
    using (auth.uid() = owner_id);

create policy "Members can view membership rows for their leagues"
    on public.league_members for select
    to authenticated
    using (
        exists (
            select 1 from public.league_members lm2
            where lm2.league_id = league_members.league_id and lm2.profile_id = auth.uid()
        )
    );

create policy "A user can add themselves as a member (join)"
    on public.league_members for insert
    to authenticated
    with check (auth.uid() = profile_id);

create index league_members_league_idx on public.league_members(league_id);
create index league_members_profile_idx on public.league_members(profile_id);

alter table public.rounds
    add constraint rounds_league_fkey
    foreign key (league_id) references public.leagues(id) on delete set null;

create policy "League members can view rounds tied to their league"
    on public.rounds for select
    to authenticated
    using (
        league_id is not null and exists (
            select 1 from public.league_members lm
            where lm.league_id = rounds.league_id and lm.profile_id = auth.uid()
        )
    );


-- Standings view. Points math per league.points_format:
--   stroke_play_points: 18 = 1st, 17 = 2nd, ... floor at 1, per completed round
--   aggregate_strokes:  "points" = negative total gross strokes, so ORDER BY
--                        total_points DESC still means "lower strokes is better"
--   match_play:         not aggregated here — match play leagues resolve via
--                        their own bracket, this view just shows rounds/wins
create or replace view public.league_standings as
with league_round_totals as (
    select
        r.league_id,
        r.id as round_id,
        hs.profile_id,
        sum(hs.strokes) as gross_total,
        count(hs.strokes) as holes_scored
    from public.rounds r
    join public.hole_scores hs on hs.round_id = r.id
    where r.league_id is not null and r.status = 'completed'
    group by r.league_id, r.id, hs.profile_id
    having count(hs.strokes) = 18
),
ranked as (
    select
        league_round_totals.*,
        rank() over (partition by round_id order by gross_total asc) as round_rank,
        count(*) over (partition by round_id) as round_field_size
    from league_round_totals
),
points as (
    select
        league_id,
        profile_id,
        round_id,
        case
            when l.points_format = 'aggregate_strokes' then -gross_total
            else greatest(1, round_field_size - round_rank + 1)
        end as round_points
    from ranked
    join public.leagues l on l.id = ranked.league_id
)
select
    p.league_id,
    p.profile_id,
    pr.display_name,
    count(distinct p.round_id) as rounds_played,
    sum(p.round_points)::numeric as total_points,
    rank() over (partition by p.league_id order by sum(p.round_points) desc) as rank
from points p
join public.profiles pr on pr.id = p.profile_id
group by p.league_id, p.profile_id, pr.display_name;
