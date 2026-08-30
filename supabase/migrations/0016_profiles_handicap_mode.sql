-- Lets a player choose how their Handicap Index is sourced: 'auto'
-- (calculated from their completed-round history, staying unset/scratch
-- until 3 full rounds — see HandicapService) or 'manual' (a number they
-- type in themselves, which HandicapService must never overwrite). Default
-- 'auto' for both new signups and existing profiles, matching current
-- behavior for everyone until they explicitly choose otherwise.
alter table public.profiles
    add column handicap_mode text not null default 'auto'
        check (handicap_mode in ('auto', 'manual'));
