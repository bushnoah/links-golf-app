# Links

Play golf with friends, wherever they are. Group play, quick game formats (stroke play, match play, skins, Nassau, Stableford), persistent leagues with season standings, and a GPS rangefinder — the core of an 18 Birdies-style app, built around playing *with people* rather than solo.

This is a working foundation, not a finished, App-Store-ready product. It's meant to be kickstarted from your terminal and built out from here.

## What's actually built

- **Auth** — email/password sign up & sign in via Supabase Auth.
- **Rounds** — create a round at a course, invite friends, pick one or more game formats.
- **Live scorecard** — hole-by-hole score entry, synced in real time across every player's phone via Supabase Realtime.
- **Game engine** — real scoring logic for stroke play, match play, skins, Nassau, and Stableford (`Links/GameEngine/`).
- **Leagues** — create or join (via invite code) a persistent league; standings are computed server-side from completed rounds via a Postgres view.
- **Friends** — send/accept friend requests, search by username.
- **GPS rangefinder** — live distance to front/center/back of the green from wherever you're standing, using CoreLocation + mapped course coordinates.
- **Stats** — scoring average, fairways hit, GIR%, putts per round, rolled up from your completed rounds.
- **Handicap index** — a simplified but recognizably-WHS-methodology Handicap Index, computed from a player's completed rounds and shown at the top of the Stats tab. See `Links/Services/HandicapService.swift` for the calculation and the deliberate simplifications it makes, and `LinksTests/HandicapServiceTests.swift` for tests checked against the official Rules of Handicapping's own worked examples. `round_participants.course_handicap` (the per-round strokes given/received) is still not auto-populated — see "What's not built yet".

## What's *not* built yet (on purpose)

- **Worldwide course coverage.** Live via GolfCourseAPI.com, called on demand (not bulk-imported — the free tier is 50 requests/day) through two Supabase Edge Functions: `course-search` proxies name search, and `course-import` pulls a selected course's full tee/par/rating/hole-handicap detail into `courses`/`course_holes` the first time someone picks it (subsequent selections reuse the saved row — see `external_source`/`external_id` in migration `0008_course_provider_import.sql`). The API key lives only as an Edge Function secret (`GOLF_COURSE_API_KEY`), never in the app. Notably, this provider doesn't return course coordinates, so imported courses won't show up in "nearby courses" or the rangefinder until someone backfills lat/long by hand — see the big comment at the top of `Links/Services/CourseService.swift` and the comments in `supabase/functions/course-import/index.ts`. Two demo courses with hand-entered coordinates are still seeded in `supabase/seed/seed_courses.sql` so the rangefinder is testable end to end without burning API calls.
- **Push notifications** for invites/turn reminders.
- **Photos/social feed**, shot tracking, club-by-club stats.
- **Apple/Google social sign-in** (email/password only for now — easy to add via Supabase's built-in OAuth providers later).
- **Per-round Course Handicap** — `round_participants.course_handicap` (used by the game engine for strokes given/received) still isn't auto-populated when a round is created; it needs to be computed from the player's Handicap Index and the round's course rating/slope (`HandicapService.courseHandicap`) at invite time.
- **Multiple tee sets per course.** `courses` now has a single course_rating/slope_rating/par (see migration `0007_handicap_ratings.sql`), not one per tee. A real course needs a `course_tees` table.
- **Full WHS fidelity** — the Handicap Index calculation skips the Playing Conditions Calculation, soft/hard caps on movement, and exceptional-score reduction. See the doc comment on `HandicapService` for the full list.

## Prerequisites

- A Mac with Xcode 15+ installed
- An [Apple Developer Program](https://developer.apple.com/programs/) account (you mentioned you already have this) — needed to run on a physical device and to eventually ship via TestFlight/App Store
- [Homebrew](https://brew.sh)
- A free [Supabase](https://supabase.com) account

## Getting started

```bash
# 1. Unzip/clone this project, then from the project root:
./scripts/setup.sh
```

That installs [XcodeGen](https://github.com/yonaskolb/XcodeGen) (what generates the `.xcodeproj` — this repo intentionally does *not* commit the Xcode project file itself, since it's generated) and runs `xcodegen generate`.

### Configuration

1. Create a new project at [supabase.com](https://supabase.com/dashboard).
2. In your Supabase project: **Project Settings → API** — copy the **Project URL** and **anon/public key**.
3. Paste them into `Config/Debug.xcconfig` (and `Config/Release.xcconfig` for a release build) as `SUPABASE_URL` and `SUPABASE_ANON_KEY`.
4. Run the database migrations, in order, either via the Supabase CLI:
   ```bash
   supabase link --project-ref YOUR-PROJECT-REF
   supabase db push
   ```
   or by pasting each file in `supabase/migrations/` into the Supabase Dashboard's SQL editor, in filename order (`0001_...` through `0008_...`).
5. Optionally load `supabase/seed/seed_courses.sql` the same way, so the rangefinder has something to show.
6. For live course search/import (GolfCourseAPI.com), sign up for a free API key at [golfcourseapi.com](https://golfcourseapi.com), then set it as an Edge Function secret and deploy the two functions:
   ```bash
   supabase secrets set GOLF_COURSE_API_KEY=your-key-here
   supabase functions deploy course-search
   supabase functions deploy course-import
   ```
   Without this, `CreateRoundView`'s course search still works against whatever's already in your `courses` table (seed data, or anything imported previously) — it just won't surface new courses from the provider.
7. Re-run `xcodegen generate` if you change `project.yml`, then:
   ```bash
   open Links.xcodeproj
   ```
8. Build and run on the iOS Simulator or your device (⌘R). Location permission prompts only work on a real device or a Simulator with a simulated location set (Simulator menu → Features → Location).

## Project layout

```
Links/
  App/          — app entry point, top-level routing, AppState
  Supabase/     — Supabase client + config
  Models/       — Codable structs matching the Postgres schema
  Services/     — one class per resource (auth, profiles, rounds, leagues, friends, courses, stats, handicap), each a thin wrapper over Supabase queries
  GameEngine/   — pure Swift scoring logic per game format, unit-testable independent of the UI/network layer
  Features/     — SwiftUI screens, grouped by feature
supabase/
  migrations/   — SQL schema + RLS policies, run in order
  seed/         — demo course data
LinksTests/     — unit tests (currently: HandicapService's pure calculation logic)
LinksQAUITests/ — an ad-hoc XCUITest-driven walkthrough, not a real regression suite
scripts/setup.sh — installs XcodeGen and generates the Xcode project
```

## Roadmap suggestions, roughly in order

1. **Get one real round played end to end** with two phones and real Supabase data — this will surface any Supabase Swift SDK API drift (the SDK evolves quickly; the realtime subscription code in `RoundService.swift` in particular is the piece most likely to need a small syntax tweak against whatever SDK version `xcodegen`/SPM resolves).
2. **Course data import script** — pick a provider, write a one-time import job.
3. **Push notifications** for round invites and "it's your turn" nudges (APNs + a Supabase Edge Function is a common pairing).
4. **Auto-populate Course Handicap** on round creation using the new `HandicapService.courseHandicap`, so the game engine's strokes-given/received is no longer always 0.
5. **Photos on rounds**, basic social feed.
6. **TestFlight** — once there's something worth putting in front of friends, archive and upload via Xcode Organizer (this is where the Apple Developer Program membership comes in).

## A note on the code

This project has been built and its unit tests run (`xcodebuild test`) against Xcode 16 / iOS 17+. Not everything has been verified against a live, fully-migrated Supabase backend, though — in particular, exercising the handicap feature end to end (real account, real completed rounds, real computed index) needs migration `0007_handicap_ratings.sql` and the seed data applied with elevated (non-anon-key) Supabase credentials, which is a one-time setup step for whoever owns the project.
