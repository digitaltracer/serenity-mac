# Serenity

Serenity is a native SwiftUI app with shared code for macOS and iOS.

It is a personal daily planner that tries to come to you: tasks, focus time, goals, routines and workouts, a journal, a weekly review and a stand-up, with nudges that arrive when something is at stake and already have the next step ready. The Mac app has these sections: Today, ActionHub, Stand-up, Journal, Goals, Routines, Weekly review, Integrations and Settings. The iPhone app has Today, Tasks, Goals and Journal tabs plus a capture button.

## Screenshots

iPhone, True Black theme. Personal task and journal text is blurred.

<p>
  <img src="docs/assets/readme/iphone-today.png" alt="Today: routines, evening shutdown, focus and Needs you" width="180">
  <img src="docs/assets/readme/iphone-today-more.png" alt="Today further down: Needs you, Next up with Plan my day, goals on pace" width="180">
  <img src="docs/assets/readme/iphone-tasks.png" alt="Tasks with Inbox, Today, Upcoming and Someday lists" width="180">
  <img src="docs/assets/readme/iphone-journal.png" alt="Journal with search and entries grouped by day" width="180">
  <img src="docs/assets/readme/iphone-nudges.png" alt="Settings, Nudges: per-device switch and the Your day nudges" width="180">
</p>

## Features

### Today
- A one-sentence briefing of the day, the day's plan (meetings, timed tasks and focus blocks side by side) and "Needs you": items that need a decision, each with the reason it is there.
- Top three for the day, snoozing, and an evening layout after 6 PM with a shutdown ritual: close what's open, pick tomorrow's top three, one journal line.
- Plan my day: focus blocks proposed in the gaps between meetings for your top tasks, booked with one tap, re-planned when a meeting moves onto one.
- Suggested: asks aimed at you from Slack and GitHub review requests, to add as a task or dismiss.
- Slipping: tasks moved three or more times (split it, book time, drop it) and goals falling behind pace (book a catch-up).

### Tasks (ActionHub)
- Tasks with projects, priorities, due dates and times, tags, subtasks and repeating schedules; list and calendar views.
- Quick capture with AI: type or say several things at once and it sorts them into tasks, journal lines and goal check-ins for you to review before saving.
- `/slack` and `/github` capture commands that turn a Slack thread or pull request link into a drafted task.
- An inbox for tasks without a day, sorted one at a time on the iPhone; delete with Undo.

### Focus
- Focus sessions of any length, open-ended or timed, linked to tasks and goals; pause, resume, extend, and an end-of-session summary.
- On the iPhone: a Live Activity on the Lock Screen and Dynamic Island while a session runs.

### Goals
- Outcome goals with a finish line, weekly or monthly targets, and areas you only keep alive, each with a pace line ("where an even pace puts you today"), quick logging with presets, pausing for a week, and a two-step goal editor.
- Progress can fill itself in from a project's tasks, completed tasks, a routine, journal entries or focus time, or be logged by hand.

### Routines and gym
- Daily, times-a-week or set-day routines by time of day, with streaks, skips and a seven-day strip.
- Workouts as a kind of routine: planned sessions and exercises, set logging with an exercise library, swapping exercises, history and progress on a Gym page. On the Mac the plan is built beside the library: preview a movement, filter by muscle or gear, add or drag it in, and see the sets per muscle as you go. Apple Watch workouts can tick the routine through HealthKit.
- 681 of the 837 library exercises move in 3D: turn the body, tap a muscle, see common mistakes as a faint ghost behind the right form, and watch the plates for your weight go on the bar. The week's sets colour a body in Progress. Movements by [TalktoFit 3D Exercises](https://github.com/cihataykas/talktofit-3d-exercises) and [gym3d](https://github.com/devteamdrew/gym3d) (MIT), exercise data by MoveKit (CC BY 4.0), steps and drawings by Everkinetic (CC BY-SA 4.0).

### Journal
- A one-line composer with mood and tags, entries grouped by day with Markdown rendered, stand-up entries shown as their items, search, and a month calendar and tag list to filter.
- The journal is only ever written by you; Serenity at most reminds you to write.

### Stand-up and weekly review
- A stand-up board built from finished tasks, GitHub and Slack, marking what is recorded and what is inferred, with a spoken script.
- A Monday weekly review with up to three findings worth acting on, a Wednesday check-in, and optional AI wording checked against your own numbers.

### Nudges
- Morning brief, routines at risk, evening shutdown and an optional journal reminder, plus work nudges you turn on: Plan my day, meeting follow-ups ("Anything from Design sync?", then say it), stand-up ready, suggested tasks and slipping.
- Buttons on notifications (Done, Tomorrow, Snooze, Skip, Move all, Start), quiet hours, quieter weekends, merging nudges that land together, and a per-device switch so a nudge doesn't arrive twice.
- On the Mac, "Keep running at login" keeps Serenity in the menu bar so planning and drafts happen with no window open.

### Voice
- Hold to talk on the iPhone capture button, ⌥Space and a menu bar capture panel on the Mac.
- OpenAI transcription with your own words list, falling back to Apple's on-device dictation with no key or no network.

### Claude
- A local MCP connector bundled with the Mac app: Claude Desktop and Claude Code can read your day and change tasks, focus, routines, goals and (if you allow it) the journal. Claude Desktop shows an interactive Today card.
- One-click setup for Claude Desktop from Settings, and a log of every change Claude made.

### iPhone extras
- Home Screen and Lock Screen widgets for the day, routines, goals and focus, with buttons that work without opening the app.

### AI providers
- Your own keys for OpenAI, Gemini, Anthropic, NVIDIA NIM or any OpenAI-compatible endpoint, with a model picker that refreshes as providers add models.
- A Cost Center with usage and spend per provider and model.

### Sync, privacy and settings
- iCloud sync of tasks, projects, journal, goals, routines, focus, workouts, stand-ups and weekly reviews between Mac and iPhone; AI keys sync through iCloud Keychain and settings through iCloud key-value storage.
- App Lock, Keychain-stored secrets, and Slack access that structurally cannot read DMs.
- Light, Midnight and True Black themes; global search and a help center.

## What The Codebase Includes

- SwiftUI app shell shared across macOS and iOS
- Local data storage with SQLite through GRDB
- Backend switching between local SQLite, Serenity Cloud, and external PostgreSQL
- Google OAuth and Google Calendar task sync
- Slack sign-in that proposes tasks from channel conversations for review
- GitHub token management
- AI credential management and usage tracking
- Local lock, biometric auth, security audit logging, and rate guarding
- Database bootstrap, migrations, backup, export, and integrity checks

## Project Structure

- `Serenity/Shared`: shared app state, views, domain models, services, and storage code
- `Serenity/macOS`: macOS app entry point, menu bar capture, login item and the Claude bridge
- `Serenity/iOS`: iPhone app entry point and phone-only screens
- `Serenity/Widgets`: Home Screen and Lock Screen widgets and the focus Live Activity
- `SerenityMCP`: the `serenity-mcp` helper that Claude Desktop and Claude Code launch
- `Serenity/Support`: platform Info.plist and entitlement files
- `SerenityTests`: unit, parity, performance, security, and UI smoke tests
- `SerenityUITests`: XCUITest walks of the iPhone app, run on a device
- `Serenity.xcodeproj`: native Xcode project with macOS and iOS app targets
- `Package.swift`: SwiftPM entry point used for the macOS build and test loop

## Dependencies

- `GRDB.swift` for SQLite access and migrations
- `PostgresNIO` for external PostgreSQL connectivity

## Development

### SwiftPM workflow

Use this for the fast macOS build and test loop.

- Build: `swift build`
- Test: `swift test`
- Run: `swift run SerenityMac`

### Environment variables

Copy `.env.example` to `.env` in the repo root and fill in values for the
integrations you want active. The app loads `.env` at startup (dev only — a
shipped `.app` launched from Finder will not). Shell variables always take
precedence over `.env`. See `.env.example` for the full list.

Google Calendar uses native Google Sign-In on macOS and iOS. Add the non-secret
`GOOGLE_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID` values to the Xcode build
settings (or an xcconfig), and make sure the reversed client ID is present as a
URL scheme in the platform Info.plist.

### Slack

Slack turns channel conversations into task proposals you accept or dismiss in
ActionHub. It needs a Slack app you create in your own workspace:

1. Create an app at api.slack.com/apps **in your workspace**, and do not
   activate public distribution. Slack throttles `conversations.history` to one
   request per minute for distributed non-Marketplace apps; an app that stays
   internal keeps the usable limits, and that is what makes the feature work.
2. Under OAuth & Permissions, enable PKCE, add the redirect URL
   `serenity://slack-oauth`, and add these **user** token scopes:
   `channels:history`, `groups:history`, `channels:read`, `groups:read`,
   `users:read`, `usergroups:read`. Do not add `im:history` or `mpim:history` —
   Serenity never asks for them, so the token it holds cannot read your DMs.
3. Put the client ID in `SLACK_CLIENT_ID` in the Xcode build settings (or an
   xcconfig). There is no client secret to store: PKCE public clients do not use
   one.

Enabling PKCE is irreversible without contacting Slack support, and it forces
rotating tokens whose refresh token expires after 30 days. Serenity refreshes on
every sync, so an app left unopened for a month needs signing in again.

Colleagues in the same workspace can connect the same app without affecting its
rate limits; a different workspace cannot, without public distribution.

### Xcode workflow

Open `Serenity.xcodeproj` in Xcode for native app development.

- `SerenityMac` builds the macOS app
- `SerenityIOS` builds the iOS app

The SwiftPM target still builds only the macOS executable. The iOS app target is provided through the Xcode project.

## Release

### iOS TestFlight

Run `scripts/release-testflight.sh` on a Mac signed in to the project's Apple
Developer team with `GoogleAuth.local.xcconfig` configured. It archives the
current checkout, including local edits, and uploads an internal-only build
of Serenity and its widget. Xcode manages the build number.

The Internal group has automatic distribution enabled for Xcode uploads.
After processing, builds appear in [TestFlight](https://appstoreconnect.apple.com/teams/d5e5a6b5-0c69-4b45-ac9a-f1463ec9d0da/apps/6847762806/testflight/ios).
`ITSAppUsesNonExemptEncryption` in the iOS `Info.plist` answers Apple's export
compliance question, and the script stops if it is missing. It is `NO` because
the app only adds standard encryption (NIOSSL, for PostgreSQL) and is not
distributed in France. Review it if either changes.
If a build stays at Ready to Test with no groups assigned, add it to a
manual internal group under Builds. The first upload used this fallback.

On iPhone, accept the invitation, install Serenity and enable Automatic
Updates in TestFlight. TestFlight uses production CloudKit, so check
schema changes before uploading.

### macOS

The macOS release helper mirrors the Pipeline release flow for a single app
target:

- Example env: `scripts/release-macos.env.example`
- Dry run ZIP: `scripts/release-macos.sh --skip-notarization --format zip`
- Signed/notarized package: `scripts/release-macos.sh --format pkg`

The script auto-loads `scripts/release-macos.env` when present. That local file
is gitignored.

## Testing

The repository includes focused tests for:

- app state and navigation behavior
- data repositories and database migrations
- cloud sync and backend switching
- authentication and security services
- integrations and AI workflows
- feature parity and performance checks

## Notes

- The default local database is bootstrapped under Application Support.
- Secrets for integrations and AI credentials are stored through the keychain-backed secret store.
- On non-macOS systems, the npm wrapper scripts no-op by design.
