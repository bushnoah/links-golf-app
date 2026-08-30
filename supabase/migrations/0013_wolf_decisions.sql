-- Persists Wolf's per-hole partner/lone decisions, which today only live in
-- ScorecardView's in-memory @State (see the TODO that's been sitting in
-- ScorecardView since Wolf shipped). That has two real consequences borne
-- out in actual play: the decision never reaches other players' devices (no
-- row to sync, unlike hole_scores), and it evaporates the moment the app is
-- backgrounded and the view gets torn down and recreated -- which is exactly
-- what happened partway through a round: selections "disappeared" at
-- hole 10, almost certainly because the app was backgrounded (screen lock,
-- switching apps to check something) between holes and SwiftUI discarded the
-- view's @State on the way back.
--
-- One row per (round, hole); upserted the same way hole_scores is.

create table public.wolf_decisions (
    round_id uuid not null references public.rounds(id) on delete cascade,
    hole_number int not null check (hole_number between 1 and 18),
    is_lone boolean not null default false,
    -- Set when is_lone = false; null for a Lone Wolf hole. profiles(id) only
    -- (not guests) -- a guest can be picked as the Wolf's partner same as
    -- any other participant, but partner_profile_id specifically needs a
    -- real profile row to reference, so guest partners aren't supported by
    -- this column shape. No round has hit that combination yet (Wolf needs
    -- exactly 4 confirmed players; guests are additive fill-in players for
    -- the single-scorekeeper case, and none of the practice rounds so far
    -- have mixed guests into a 4-player Wolf game), so it's deferred rather
    -- than solved speculatively here.
    partner_profile_id uuid references public.profiles(id),
    updated_at timestamptz not null default now(),
    primary key (round_id, hole_number),
    constraint wolf_decision_shape check (
        (is_lone = true and partner_profile_id is null)
        or (is_lone = false and partner_profile_id is not null)
    )
);

alter table public.wolf_decisions enable row level security;

-- Same audience as hole_scores/round_participants: anyone in the round.
create policy "Participants can view wolf decisions in their rounds"
    on public.wolf_decisions for select
    to authenticated
    using (public.is_round_participant(round_id, auth.uid()));

-- Deliberately as open as the client always was: any confirmed participant
-- could tap the Wolf buttons before this table existed (the decision just
-- lived in whoever's device happened to render the tap), so this isn't
-- narrowing that down to the scorekeeper/creator -- it's giving the existing
-- behavior a server-side home. Tighten later if that turns out to cause
-- real conflicts in practice.
create policy "Participants can set wolf decisions in their rounds"
    on public.wolf_decisions for insert
    to authenticated
    with check (public.is_round_participant(round_id, auth.uid()));

create policy "Participants can update wolf decisions in their rounds"
    on public.wolf_decisions for update
    to authenticated
    using (public.is_round_participant(round_id, auth.uid()));

create trigger wolf_decisions_set_updated_at
    before update on public.wolf_decisions
    for each row execute function public.set_updated_at();

-- Same live-sync mechanism as hole_scores, so a Wolf pick on one device
-- shows up on everyone else's screen without a manual refresh.
alter publication supabase_realtime add table public.wolf_decisions;
