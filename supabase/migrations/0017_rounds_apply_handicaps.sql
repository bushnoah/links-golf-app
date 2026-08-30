-- Per-round choice of whether GameEngine scorers apply course handicaps at
-- all, set once at creation (CreateRoundView) alongside game format. Default
-- true matches every round created before this existed. When false,
-- ScorecardView.scoringPlayers() forces every player's effective
-- courseHandicap to 0 before building ScoringInput, which zeroes out
-- strokes-received in every scorer (StrokePlayScorer, StablefordScorer,
-- NassauScorer, MatchPlayScorer, SkinsScorer, WolfScorer) without touching
-- any of them individually -- a true gross-only round.
alter table public.rounds
    add column apply_handicaps boolean not null default true;
