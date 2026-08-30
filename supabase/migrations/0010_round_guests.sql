-- Guest players: lets a round's scorekeeper fill out the group with named
-- players who don't have (and may never have) a Links account. Without this,
-- every participant has to be a real registered profile, which defeats the
-- point of "I'll keep score for the group" (0009_scorekeeper.sql) — a
-- scorekeeper with zero friends added yet has no way to reach Wolf's
-- required 4 players, for example.
--
-- public.profiles.id is a hard FK to auth.users(id), so a guest can't be
-- represented as a fake profiles row (there's no auth user behind it, and we
-- don't want to fabricate one). Guests get their own table instead, and
-- round_participants/hole_scores are widened to point at *either* a real
-- profile *or* a guest.

create table public.round_guests (
    id uuid primary key default gen_random_uuid(),
    round_id uuid not null references public.rounds(id) on delete cascade,
    display_name text not null,
    added_by uuid not null references public.profiles(id),
    created_at timestamptz not null default now()
);

alter table public.round_guests enable row level security;

-- Viewable by anyone who's a participant in that round — same audience as
-- round_participants/hole_scores. Routed through is_round_participant()
-- (from 0006_fix_recursive_rls.sql) rather than an inline subquery so this
-- runs security definer and doesn't depend on the calling user already being
-- visible under round_participants' own RLS.
create policy "Participants can view guests in their rounds"
    on public.round_guests for select
    to authenticated
    using (public.is_round_participant(round_id, auth.uid()));

-- Insertable only by that round's scorekeeper. This does mean a round's
-- *creator* can't add guests unless they've also set themselves as
-- scorekeeper — deliberate, not an oversight: guests have no auth identity
-- of their own, so someone has to be entering scores on their behalf for the
-- whole round, which is exactly what the scorekeeper role means. A round
-- with guests in it but no scorekeeper would have unscoreable players. The
-- app enforces this in practice by only exposing "add a guest" when the
-- single-scorekeeper toggle is on and the creator is that scorekeeper
-- (CreateRoundView), so this policy is just the server-side backstop.
create policy "The round's scorekeeper can add guests"
    on public.round_guests for insert
    to authenticated
    with check (auth.uid() = public.round_scorekeeper(round_id));

create index round_guests_round_idx on public.round_guests(round_id);


-- round_participants: profile_id becomes optional, guest_id fills in for
-- guest rows.

alter table public.round_participants
    alter column profile_id drop not null;

alter table public.round_participants
    add column guest_id uuid references public.round_guests(id) on delete cascade;

alter table public.round_participants
    add constraint round_participants_profile_xor_guest
    check (
        (profile_id is not null and guest_id is null)
        or (profile_id is null and guest_id is not null)
    );

-- The existing `unique (round_id, profile_id)` constraint is untouched by
-- this migration and doesn't need adjusting: Postgres unique constraints
-- treat NULLs as distinct from one another, so any number of guest rows
-- (profile_id null) in the same round can coexist under it already. It only
-- ever fires when profile_id is non-null, which is exactly the real-profile
-- case it was meant to guard. Add the equivalent guard for the guest side so
-- the same guest can't be added to a round twice.
alter table public.round_participants
    add constraint round_participants_round_id_guest_id_key unique (round_id, guest_id);


-- hole_scores: same profile_id/guest_id widening, same reasoning.

alter table public.hole_scores
    alter column profile_id drop not null;

alter table public.hole_scores
    add column guest_id uuid references public.round_guests(id) on delete cascade;

alter table public.hole_scores
    add constraint hole_scores_profile_xor_guest
    check (
        (profile_id is not null and guest_id is null)
        or (profile_id is null and guest_id is not null)
    );

-- Same NULL-distinctness reasoning as round_participants above: the existing
-- `unique (round_id, profile_id, hole_number)` constraint already permits
-- multiple guest rows (profile_id null) per hole without collision. Add the
-- guest-side equivalent so one guest can't get two strokes entries for the
-- same hole.
alter table public.hole_scores
    add constraint hole_scores_round_id_guest_id_hole_number_key unique (round_id, guest_id, hole_number);

-- Guest score rows can ONLY ever be written by the round's scorekeeper —
-- there's no auth identity behind a guest, so the existing
-- `auth.uid() = profile_id` self-entry clause can never match a guest row
-- (profile_id is null there) and is simply inert for them.
--
-- Whether that leaves guest rows writable at all comes down to the other
-- clause, `auth.uid() = public.round_scorekeeper(hole_scores.round_id)` —
-- added in 0009_scorekeeper.sql for a different reason (letting a
-- scorekeeper enter scores for real participants instead of themselves) but
-- written generally enough that it already covers guest rows too: it says
-- nothing about profile_id/guest_id, it grants the scorekeeper write access
-- to *every* row in their round. So the insert/update policies from
-- 0009_scorekeeper.sql need no changes here — re-verified below rather than
-- taken on faith, since "the old policy happens to already be correct" is
-- exactly the kind of claim worth double-checking in a migration comment:
--
--   insert/update ... with check/using (
--       auth.uid() = profile_id
--       or auth.uid() = public.round_scorekeeper(hole_scores.round_id)
--   )
--
-- If self-entry is ever restricted to exclude scorekeepers from writing
-- non-guest rows too, that clause's meaning would narrow and guest rows
-- would need their own explicit `guest_id is not null and auth.uid() =
-- round_scorekeeper(...)` branch at that time — flagging it here so that
-- future change doesn't silently break guest scoring.
