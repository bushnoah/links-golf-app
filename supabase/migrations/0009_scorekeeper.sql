-- Single scorekeeper (v2 feature anticipated in 0003_rounds_scores.sql): lets
-- one participant optionally enter scores for the whole group instead of
-- everyone self-entering. Nullable and defaulted to null, so existing rounds
-- (and any round that doesn't opt in) keep today's self-entry-only behavior.

alter table public.rounds
    add column scorekeeper_id uuid references public.profiles(id);

-- Resolves a round's designated scorekeeper, if any. A plain subquery on
-- `rounds` from within the hole_scores policies below would be safe on its
-- own — rounds' select policy queries round_participants, not hole_scores or
-- itself, so there's no cycle like the one 0006 fixed. Still routed through a
-- security definer function for the same reason 0006 introduced
-- is_round_participant(): it runs as owner, so it bypasses rounds' RLS
-- instead of depending on the calling user already being a visible
-- participant, and keeps this in one place rather than repeating the
-- subquery in both policies below.
create or replace function public.round_scorekeeper(check_round_id uuid)
returns uuid
language sql
security definer
set search_path = public
stable
as $$
    select scorekeeper_id from public.rounds where id = check_round_id;
$$;

drop policy if exists "Players can enter their own scores" on public.hole_scores;

create policy "Players can enter their own scores"
    on public.hole_scores for insert
    to authenticated
    with check (
        auth.uid() = profile_id
        or auth.uid() = public.round_scorekeeper(hole_scores.round_id)
    );

drop policy if exists "Players can update their own scores" on public.hole_scores;

create policy "Players can update their own scores"
    on public.hole_scores for update
    to authenticated
    using (
        auth.uid() = profile_id
        or auth.uid() = public.round_scorekeeper(hole_scores.round_id)
    );
