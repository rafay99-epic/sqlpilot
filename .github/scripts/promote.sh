#!/bin/bash
# promote.sh: ships dev to students by opening the release PR into main.
#
# Feature PRs squash into dev. A release is one commit on main whose files are
# exactly dev's, so main gets one commit per release (version 0.<commits on
# main>) and a linear history. Squash-merging dev into main itself would leave
# the branches with no shared history, and every later dev -> main PR would
# conflict. So this builds that one commit on top of main, pushes it as
# promote/0.N and opens a PR from it. Squash and merge it once CI is green; the
# merge to main publishes the release.
#
#   .github/scripts/promote.sh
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
# commit whose files match main's (the merge-base before the first release).
released=$(git log --format='%H %T' "$dev" | awk -v t="$(git rev-parse "$main^{tree}")" '$2 == t && !f { print $1; f = 1 }')
[ -n "$released" ] || released=$(git merge-base "$main" "$dev")
changes=$(git log --format='- %s' "$released..$dev")

commit=$(git commit-tree "$dev^{tree}" -p "$main" -m "$title" -m "$changes")
# No release PR is open (checked above), so a promote/0.N left by an earlier
# run that died before opening its PR is safe to replace.
git push --quiet --force origin "$commit:refs/heads/$branch"
gh pr create --base main --head "$branch" --title "$title" --body "$changes"
echo "Squash and merge that PR once CI is green to publish SQLPilot $version."
