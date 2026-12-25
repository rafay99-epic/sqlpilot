<img src="assets/icon-install.png" width="96" align="right" alt="">

# SQLPilot

[![CI](https://github.com/rafay99-epic/sqlpilot/actions/workflows/ci.yml/badge.svg)](https://github.com/rafay99-epic/sqlpilot/actions/workflows/ci.yml)

SQLPilot is a small Mac app (Apple Silicon or Intel) that gives students a local SQL Server for .NET coursework, plus an SSMS-style editor.

- installs whatever is missing (Rosetta, Docker Desktop, .NET SDK, and VS Code or Cursor if neither is there, the student picks) behind one password prompt, with no Terminal
- runs SQL Server 2022 Developer Edition in Docker, sized to the Mac's RAM and CPUs
- has a switch to start and stop the server (Stop quits Docker too, unless other containers are running), a health check of every part, and one Repair button
- sets up Microsoft's SQL Server extension in VS Code, Cursor, or both, and opens it connected, on its Object Explorer (like SSMS)
- has a Databases tab: drop a professor's `.bak` or `.sql` file to open it, back up and restore, copy a connection string with the database's name in it, and add Microsoft's AdventureWorks sample
- lives in the menu bar too, with Start, Stop, Open SQL Editor (starts the server first if it's off) and Copy Problem Report
- keeps a daily log of everything it does, including crashes
- updates itself: checks GitHub for a new release on launch and every 6 hours, installs it in place (through Homebrew when it came from the cask), then brings the student's tools up to date too

## Install

With Homebrew:

```
brew install --cask rafay99-epic/apps/sqlpilot
```

Or download it from **[sqlpilot.rafay99.com](https://sqlpilot.rafay99.com)** (the button always serves the [latest release](https://github.com/rafay99-epic/sqlpilot/releases/latest)), open the DMG and drag SQLPilot to Applications. Needs macOS 14 or later. Every build is signed with the Syntax Labs Developer ID and notarized by Apple.

Open SQLPilot and press **Install**. Your Mac asks for its password once; setup takes about 10 minutes.

## Logs

Everything SQLPilot and its setup script do lands in one file per day:

```
~/Library/Logs/SQLPilot/2026-11-25.log
```

Launches, installs and repairs, start and stop, state changes, updates, errors with their exit codes, and crashes (uncaught exceptions, fatal signals, and an unclean exit noticed on the next launch). Logs older than 14 days are deleted. In the app: **Help > Show Today's Log**, **Open Logs Folder**, or **Copy Problem Report** (log tail plus health checks, password masked) to send to a teacher. The menu bar icon's menu has the log and the problem report too. App lines also show in Console.app under `com.syntaxlabtechnology.sqlpilot`.

## Channels

SQLPilot comes in two builds that install side by side and never share anything:

| | Stable | Dev |
|---|---|---|
| Who | students, and you day to day | you, testing a branch |
| Built by | CI on every release to `main` (`make-dmg.sh`, Release) | `apps/desktop/dev.sh` or Xcode (Debug) |
| App | SQLPilot, `com.syntaxlabtechnology.sqlpilot` | SQLPilot Dev, `com.syntaxlabtechnology.sqlpilot.dev`, red icon |
| SQL Server | container `sqlserver`, port 1433 | container `sqlserver-dev`, port 14333 |
| Password, config | `~/.sqlserver-mac` | `~/.sqlserver-mac-dev` |
| Terminal helper | `sqlserver` | `sqlserver-dev` |
| Editor profile | "Local SQL Server" | "Local SQL Server (Dev)" |
| Logs | `~/Library/Logs/SQLPilot` | `~/Library/Logs/SQLPilot Dev` |
| Updates | itself and the student's tools | never; it's whatever the branch is |

So Install, Repair, Stop and the rest can be tested in Dev without touching your real server or its databases. Docker Desktop, .NET and the editors are shared, since there is one of each per Mac. Running both servers at once needs room for both in the Docker VM.

The channel follows the build configuration: `project.yml` sets the name and bundle id per configuration, `Channel.swift` picks Dev for Debug builds and passes it to `setup.sh` as `SQLPILOT_CHANNEL`. `make-dmg.sh` refuses to package anything but Stable.

## Versions

Every build is `0.<number of commits>`, like Vitals: the 42nd commit on `main` ships as `0.42`. CI computes it from the git history; `dev.sh` and `make-dmg.sh` do the same locally.

## Layout

```
apps/website/      landing page (Vite, React, Tailwind), deployed on Vercel
apps/desktop/      SwiftUI app (XcodeGen project)
  Sources/SQLPilot/
    App/           entry point, menus, version, move-to-Applications
    Models/        ServerModel (state + actions), Updater, editors, phases, health checks
    Services/      runs setup.sh, parses its output, logging, crash reporting
    Views/         screens and small components
  Tests/           unit tests (status parsing, report masking, update checks)
  dev.sh           SQLPilot Dev build / unit tests
  make-dmg.sh      signed, notarized DMG into dist/
scripts/           the engine, bundled into the app
  setup.sh         entry point: setup (install or repair), status, start, stop, databases
  update.sh        installs an update after the app quits, then reopens it
  lib/             one file per job: ui, log, plan, system, docker, install,
                   steps, server, status, editor, helper, databases, upgrade
  sqlserver        the Terminal helper setup installs
tests/
  unit.sh          fast setup.sh and update.sh tests, no Docker (CI runs these)
  stress.sh        everything, in a sandboxed container, plus a load test
packaging/homebrew the cask template the release CI pushes to the tap
.github/           CI workflow and its signing and cask scripts
assets/            icon drawing code and previews
```

The app holds no install logic. It runs the bundled `scripts/setup.sh` with `SQLSETUP_UI=1`, which prints `kind|...` lines (`progress`, `detail`, `error`, `check`, `state`) that the app renders.

## SQL editor

SQLPilot works with VS Code and Cursor. Setup and Repair configure every one that's installed (SQL Server extension, a C# extension, and the saved "Local SQL Server" connection). If neither is installed, the student picks one on the Install screen (or at the Terminal prompt) and setup installs it. With both installed, a picker next to **Open** chooses which one opens; the `sqlserver ui` helper uses the same pick.

There is only ever one SQL Server. Both editors save the same "Local SQL Server" profile (same container, port and password), so VS Code and Cursor can be open at the same time on the same databases, and the switch in SQLPilot turns that one server on and off for both. Setup is locked so two runs can't overlap, and the upgrade pass leaves the saved connections alone.

## Databases tab

Everything in it runs through the same `sqlserver` helper as Terminal, so the two behave alike. While a job runs, the switch, Repair and updates are locked, so nothing stops the server halfway. The saved editor connections aren't involved.

- A `.bak` whose database name is taken asks: keep both, or replace. Replacing first checks the new file and saves the old database to `~/SQLPilot Backups`; if the restore still fails, the old one comes back online.
- A `.sql` file asks where to run. A script that names no database gets a new one by default, since it would otherwise create its tables in SQL Server's own `master`. Scripts saved by SSMS (UTF-16) work.

## Updates

The app checks the [latest release](https://github.com/rafay99-epic/sqlpilot/releases/latest) on launch and every 6 hours (**SQLPilot > Check for Updates…** checks now). **Update** quits the app and hands over to `scripts/update.sh`, which upgrades the Homebrew cask when SQLPilot came from it, otherwise downloads the DMG, and only installs an app of the right version signed with the Syntax Labs Developer ID. Then it reopens SQLPilot. The database keeps running throughout. Dev builds don't check.

On the first launch of a new version, the app runs `setup.sh upgrade` once, shown as "Updating tools…":

- the SQL Server and C# extensions, installed in an editor that is missing one (editors keep them up to date themselves)
- dotnet-ef, updated to the newest release for the installed .NET major version
- the newest SQL Server 2022 image. When it changed, the container moves onto it with the same port, limits and volume, so every database stays. The old container is kept until the new one is ready and comes back if it isn't. The server ends on or off, as it was. If Docker is off, SQLPilot starts it for the update and quits it again after (unless other containers came up with it). Without internet, the pass runs again on the next launch.

It only updates what's installed. Docker Desktop, VS Code, Cursor and the .NET SDK update themselves. A fresh install skips the pass (setup just got the newest), and a pass that fails runs again on the next launch. Repair also installs missing extensions and brings dotnet-ef up to date.

Cursor needs one more thing. Its extension store ships the SQL Server extension with only the Linux build of the database service it connects through, so on a Mac the first connection after every extension update would wait for a 90 MB download, which can stall. Setup downloads the Mac build up front, and SQLPilot checks for it in the background whenever it opens or comes to the front.

Versions come from the commit count (see Versions), so every merge to `main` is a new version and gets this pass.

## Sizing

| Mac RAM | SQL Server gets | CPUs |
|---|---|---|
| 8 GB | 2.5 GB (SQL Server's minimum) | 2 |
| 16 GB | 4 GB | half the cores |
| 24 to 32 GB | 6 GB | half, max 6 |
| 36 GB+ | 8 GB | max 6 |

Override with `MSSQL_MEMORY_MB` and `MSSQL_CPUS`. The server listens on `127.0.0.1` only.

## Terminal use

`scripts/setup.sh` also works on its own (`setup`, `status`, `start`, `stop`, `editors`, `upgrade`), and setup installs a `sqlserver` helper:

```
sqlserver ui [vscode|cursor]         open the SQL editor connected, Object Explorer like SSMS
sqlserver restore ~/Downloads/X.bak  restore a backup (Windows .bak files work); asks before replacing a database
sqlserver backup SchoolDb            save a database to SchoolDb.bak
sqlserver run script.sql [db]        run a script (--new creates the database first)
sqlserver info | stop | start        details, or control the server
```

## Development

```
apps/desktop/dev.sh           build and open SQLPilot Dev (see Channels)
apps/desktop/dev.sh test      unit tests
tests/unit.sh                 setup.sh and update.sh tests without Docker
tests/stress.sh               all setup.sh tests in a sandbox (container sqlstress, port 14339)
apps/desktop/make-dmg.sh      build, sign and notarize (uses the Apple account signed in to Xcode)
```

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Releases

Work lands on `dev` (the default branch) through squash-merged pull requests. `main` is what students get: it only moves when a release PR from `.github/scripts/promote.sh` is squash-merged, one commit per release. To ship, run **Actions > Release**: it opens that PR and merges it once CI is green. Both branches keep a linear history and need the **Scripts** and **App** checks; the full flow is in [CONTRIBUTING.md](CONTRIBUTING.md).

Each merge to `main` runs [CI](.github/workflows/ci.yml), which tests, builds, signs, notarizes, publishes release `v0.<commits>` with `SQLPilot.dmg` (notes: the changes listed in the release PR), and bumps the cask in [rafay99-epic/homebrew-apps](https://github.com/rafay99-epic/homebrew-apps).

Repo secrets the release job needs. There are no ad-hoc builds: if a signing secret is missing the release fails before anything is published.

| Secret | What |
|---|---|
| `MACOS_DEVELOPER_ID_P12` | base64 of the Developer ID Application certificate (.p12) |
| `MACOS_DEVELOPER_ID_PASSWORD` | its export password |
| `APPLE_API_KEY` | contents of the App Store Connect API key (`AuthKey_XXXX.p8`) |
| `APPLE_API_KEY_ID`, `APPLE_API_ISSUER` | the key's ID and issuer ID |
| `TAP_TOKEN` | fine-grained token with Contents read/write on `homebrew-apps` (the shared tap token; without it the cask bump is skipped) |
| `RELEASE_TOKEN` | fine-grained token with Contents, Pull requests and Workflows read/write on `sqlpilot`, for the **Release** button |

The website is the Vercel project `sqlpilot` (root directory `apps/website`). Vercel deploys every push to `main` and previews every PR.

Made by Syntax Lab Technology. Developer: Abdul Rafay ([rafay99.com](https://rafay99.com)).
