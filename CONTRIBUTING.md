# Contributing to SQLPilot

How changes get from a branch to students' Macs.

## Branches

| Branch | What it is | How it moves |
|---|---|---|
| `dev` | the default branch, where all work lands | squash-merged PRs from feature branches |
| `main` | what students run (Prod) | squash-merged release PRs from `promote.sh` only |
| `feat/…`, `fix/…`, `chore/…` | one change each | branched from `dev`, deleted after merge |

Both `dev` and `main` are protected: no direct pushes, no force pushes, no deletion, linear history, and the **Scripts** and **App** checks must pass and the branch must be up to date before merging. Squash and merge is the only merge button, so each PR becomes one commit.

## Making a change

1. Branch from the latest `dev`:
   ```
   git fetch origin && git switch -c feat/short-name origin/dev
   ```
2. Build and try it as **SQLPilot Dev** with `apps/desktop/dev.sh`. It runs next to the real SQLPilot with its own SQL Server, so you can install, repair and stop freely (see Channels in the README).
3. Run the tests: `tests/unit.sh` and `apps/desktop/dev.sh test`. `tests/stress.sh` runs the Docker parts in a sandbox.
4. Rebase onto `origin/dev` before opening the PR, and again if `dev` moves (GitHub asks for an up-to-date branch).
5. Open a PR into `dev` (the default, so `gh pr create` picks it).

### PR title and description

The title becomes the commit on `dev` and a line in the release notes, so write it for a student or a teacher reading what changed. Use conventional commits: `feat: restore .bak files from the app`, `fix(setup): Docker VM fits 8 GB Macs`, `chore: …`, `ci: …`, `docs: …`.

The description becomes the commit body. Open with the problem in a sentence or two, then how it's solved and how you checked it.

## Releasing

When `dev` is ready to ship, open **Actions > Release > Run workflow**. That's the whole release.

It runs `.github/scripts/promote.sh --merge`, which opens `release: SQLPilot 0.N` from a `promote/0.N` branch: one commit on top of `main` whose files are exactly `dev`'s, listing every change since the last release. The PR has auto-merge on, so it squash-merges once CI is green. CI then builds, signs, notarizes and publishes `v0.N` with those notes, and bumps the Homebrew cask. Installed copies see the update on their next check (launch, or every 6 hours) and install it when the student clicks **Update**.

To review the release PR before it merges, run `.github/scripts/promote.sh` locally instead; it opens the same PR without auto-merge. The workflow needs the `RELEASE_TOKEN` secret (see the top of [release.yml](.github/workflows/release.yml)) and the repo's **Allow auto-merge** setting.

CI's **Source branch** check fails any PR into `main` that isn't a `promote/*` branch with exactly `dev`'s files, so nothing reaches students without going through `dev` first. If `dev` moves while a release PR is open, the check fails on the next run: close the PR and run `promote.sh` again. Keep the PR description when you squash; it becomes the release notes. A fix students need urgently goes the same way: PR into `dev`, then promote.

Why not merge `dev` into `main` directly? Squash merging gives `main` a commit that `dev` doesn't have, so the two branches stop sharing history and every later `dev` → `main` PR would conflict. Building the release commit on top of `main` avoids that and keeps both histories linear.

## Versions

Every commit on `main` is a release, and its version is `0.<commits on main>`. Commits on `dev` don't change it. Dev builds count the commits on your branch instead, so their version never matches a release.
