-- 0013 deferred guest partners with a comment noting no round had hit that
-- combination yet -- this round did (a guest picked as Wolf's partner in a
-- 4-player game), and the profiles-only FK on partner_profile_id rejected it:
-- "insert or update on table wolf_decisions violates foreign key constraint
-- wolf_decisions_partner_profile_id_fkey". Mirrors the profile_id/guest_id
-- split hole_scores already uses for exactly this reason.

alter table public.wolf_decisions
    add column partner_guest_id uuid references public.round_guests(id);

alter table public.wolf_decisions
    drop constraint wolf_decision_shape;

alter table public.wolf_decisions
    add constraint wolf_decision_shape check (
        (is_lone = true and partner_profile_id is null and partner_guest_id is null)
        or (is_lone = false and (
            (partner_profile_id is not null and partner_guest_id is null)
            or (partner_profile_id is null and partner_guest_id is not null)
        ))
    );
