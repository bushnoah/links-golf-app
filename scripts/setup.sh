#!/usr/bin/env bash
# One-time setup: installs XcodeGen if needed and generates the .xcodeproj.
# Run from the project root: ./scripts/setup.sh
set -euo pipefail

if ! command -v xcodegen &> /dev/null; then
    echo "XcodeGen not found — installing via Homebrew..."
    if ! command -v brew &> /dev/null; then
        echo "Homebrew is required. Install it from https://brew.sh, then re-run this script." >&2
        exit 1
    fi
    brew install xcodegen
fi

echo "Generating Links.xcodeproj..."
xcodegen generate

echo ""
echo "Done. Next steps:"
echo "  1. Fill in Config/Debug.xcconfig (and Release.xcconfig) with your Supabase project URL + anon key."
echo "  2. Run your Supabase migrations: supabase db push  (or paste the SQL files in supabase/migrations/ into the Supabase SQL editor, in order)"
echo "  3. Optionally load supabase/seed/seed_courses.sql so the rangefinder has demo data."
echo "  4. open Links.xcodeproj"
