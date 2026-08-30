-- Adds the missing DELETE policy on rounds.
--
-- Without an explicit policy for a given command, RLS denies it outright.
-- rounds has always had INSERT (0003), SELECT (0003, 0011), and UPDATE
-- (0003) policies, but no DELETE -- so a round could never actually be
-- removed once created, even by its own creator. Restricted the same way as
-- "The creator can update round details" from 0003_rounds_scores.sql.
create policy "The creator can delete their round"
    on public.rounds for delete
    to authenticated
    using (auth.uid() = created_by);
