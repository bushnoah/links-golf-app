-- Fixes "new row violates row-level security policy for table rounds" on
-- round creation.
--
-- RoundService.createRound() does `.insert(...).select().single()`, which
-- asks PostgREST to hand back the newly-inserted row (Prefer:
-- return=representation -> INSERT ... RETURNING under the hood). Under RLS,
-- returning a row from an INSERT is subject to the table's SELECT policies,
-- evaluated as part of that same INSERT statement.
--
-- The only SELECT policy on rounds (0003_rounds_scores.sql) requires an
-- existing round_participants row for the caller:
--
--   exists (select 1 from round_participants rp
--           where rp.round_id = rounds.id and rp.profile_id = auth.uid())
--
-- but the creator's own participant row isn't inserted until a second,
-- later statement (RoundService.createRound's addParticipants call, which
-- runs only after the rounds insert has already returned). So at the exact
-- moment the RETURNING clause is evaluated, no round_participants row for
-- the creator exists yet -- the select-back fails RLS, and Postgres surfaces
-- that as "new row violates row-level security policy for table rounds",
-- indistinguishable at the client from a WITH CHECK failure on the insert
-- itself. Confirmed by reproducing the exact statement via `set local role
-- authenticated; set local request.jwt.claims ...` in the SQL editor: the
-- WITH CHECK clause (auth.uid() = created_by) is satisfied, but the
-- RETURNING-triggered SELECT is not.
--
-- Fix: let a round's creator always see it, independent of whether their
-- own round_participants row has been inserted yet.

drop policy if exists "Participants can view their rounds" on public.rounds;

create policy "Participants can view their rounds"
    on public.rounds for select
    to authenticated
    using (
        auth.uid() = created_by
        or exists (
            select 1 from public.round_participants rp
            where rp.round_id = rounds.id and rp.profile_id = auth.uid()
        )
    );
