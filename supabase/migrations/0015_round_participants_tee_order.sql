-- Wolf's rotation order was implicitly whatever fetchParticipants() happened
-- to return -- stable within a session after 0012's ".order(id)" fix, but
-- that id-lexicographic order has no relationship to an actual chosen tee
-- order, and can shift if the participant set changes shape between one
-- viewing of a round and the next (e.g. a guest added mid-round sorts
-- wherever its random UUID happens to land, not at the end). This gives the
-- creator an explicit, persisted order to set -- manually or randomized --
-- so "who's the Wolf on hole N" stays fixed for the life of the round.

alter table public.round_participants
    add column tee_order integer;

-- The existing update policy only lets a participant touch their own row
-- (for accepting/declining their invite) -- nothing let the creator reorder
-- everyone else's rows. Mirrors the creator-scoped policies already on
-- rounds itself (update/delete); broad on purpose (whole-row update, not
-- just tee_order) rather than narrowing to a single column, consistent with
-- how permissive the rest of this table's policies already are.
create policy "The creator can set tee order for their round"
    on public.round_participants for update
    to authenticated
    using (
        exists (
            select 1 from public.rounds r
            where r.id = round_participants.round_id and r.created_by = auth.uid()
        )
    );
