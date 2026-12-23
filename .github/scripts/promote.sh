#!/bin/bash
# promote.sh: ships dev to students by opening the release PR into main.
#
# Feature PRs squash into dev. A release is one commit on main whose files are
# exactly dev's, so main gets one commit per release (version 0.<commits on
# main>) and a linear history. Squash-merging dev into main itself would leave
# the branches with no shared history, and every later dev -> main PR would
# conflict. So this builds that one commit on top of main, pushes it as
# promote/0.N and opens a PR from it. Squash and merge it once CI is green; the
# merge to main publishes the release. --merge turns on auto-merge so that
# happens by itself (the Release workflow runs it that way).
#
#   .github/scripts/promote.sh [--merge]
set -euo pipefail

git fetch --quiet origin main dev
main=refs/remotes/origin/main
dev=refs/remotes/origin/dev

if git diff --quiet "$main" "$dev"; then
  echo "dev already matches main. Nothing to release."
  exit 0
fi
open=$(gh pr list --base main --state open --json url --jq '.[].url')
if [ -n "$open" ]; then
  echo "A PR into main is already open: $open"
  echo "Merge or close it first. If dev moved since, close it and run this again."
  exit 1
fi

version="0.$(($(git rev-list --count "$main") + 1))"
branch="promote/$version"
title="release: SQLPilot $version"

# What's new: dev's commits since the last release, which is the newest dev
# commit whose files match main's. None matches only if main changed outside
# this flow (an admin bypass); then fall back to the merge-base, which can list
# changes an earlier release already shipped.
released=$(git log --format='%H %T' "$dev" | awk -v t="$(git rev-parse "$main^{tree}")" '$2 == t && !f { print $1; f = 1 }')
stale_notes=
if [ -z "$released" ]; then
  released=$(git merge-base "$main" "$dev")
  stale_notes=1
fi
changes=$(git log --format='- %s' "$released..$dev")

commit=$(git commit-tree "$dev^{tree}" -p "$main" -m "$title" -m "$changes")
# No release PR is open (checked above), so a promote/0.N left by an earlier
# run that died before opening its PR is safe to replace.
git push --quiet --force origin "$commit:refs/heads/$branch"
gh pr create --base main --head "$branch" --title "$title" --body "$changes"
if [ -n "$stale_notes" ]; then
  echo "Warning: main has changes that didn't come from dev, so the notes may repeat"
  echo "earlier releases. The PR body becomes the release notes: trim it, then merge."
  # Fail the Release button so a release that won't merge by itself doesn't look shipped.
  [ "${1:-}" != --merge ] || exit 1
elif [ "${1:-}" = --merge ]; then
  # Needs Settings > General > "Allow auto-merge" (on since the dev/main split).
  gh pr merge "$branch" --squash --auto || {
    echo "Couldn't turn on auto-merge. Check that Settings > Allow auto-merge is on, then merge the PR by hand."
    exit 1
  }
  echo "It merges by itself once CI is green, and that publishes SQLPilot $version."
  exit 0
fi
echo "Squash and merge that PR once CI is green to publish SQLPilot $version."
