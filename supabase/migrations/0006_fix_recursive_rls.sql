-- Fixes "infinite recursion detected in policy for relation round_participants"
-- (and the same latent bug in league_members).
--
-- The original SELECT policies checked "is the current user a
-- participant/member of this round/league" by querying the SAME table from
-- within its own RLS policy (round_participants querying round_participants,
-- league_members querying league_members). Evaluating the policy requires
-- running that inner query, which triggers the policy again, forever.
--
-- Fix: move the membership check into a security definer function. Because
-- the function runs as its owner (not the calling user), its internal query
-- bypasses RLS entirely instead of re-triggering the policy, breaking the
-- recursion.

create or replace function public.is_round_participant(check_round_id uuid, check_profile_id uuid)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
    select exists (
        select 1 from public.round_participants
        where round_id = check_round_id and profile_id = check_profile_id
    );
$$;

drop policy if exists "Participants can view round participant rows" on public.round_participants;

create policy "Participants can view round participant rows"
    on public.round_participants for select
    to authenticated
    using (public.is_round_participant(round_id, auth.uid()));


create or replace function public.is_league_member(check_league_id uuid, check_profile_id uuid)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
    select exists (
        select 1 from public.league_members
        where league_id = check_league_id and profile_id = check_profile_id
    );
$$;

drop policy if exists "Members can view membership rows for their leagues" on public.league_members;

create policy "Members can view membership rows for their leagues"
    on public.league_members for select
    to authenticated
    using (public.is_league_member(league_id, auth.uid()));
