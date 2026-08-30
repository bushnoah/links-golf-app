-- Per-round choice of whether the putts stepper is shown during score entry
-- (ScorecardView), set at creation (CreateRoundView) and toggleable mid-round
-- by the creator from the "..." menu (ScorecardView). Default true so the
-- stepper shows up for every round unless explicitly turned off. No new RLS
-- policy needed -- "The creator can update round details" (0003) already
-- covers updates to this column same as apply_handicaps (0017).
alter table public.rounds
    add column track_putts boolean not null default true;
