# Proactive Serenity

**Goal:** Serenity comes to you at the right moment with something already prepared, instead of waiting to be opened. Today the only thing that reaches out is the due-task notification; the briefing, stand-up, weekly review and shutdown all wait for you.

**Design canvas:** https://claude.ai/artifact/5ssFWCWL8FRvBdB2G7U2xG

Status: ideas agreed on 2026-12-06. Phase 1 built on 2026-12-06 (items 1–5 and Settings › Nudges); items 6–10 built the same day; only the Later items remain. This file is the place to plan them further.

---

## Principles

- **Prepared, then one tap.** Every nudge arrives with the work done (a draft, a plan, a list) and one tap accepts it.
- **Nothing important happens silently.** Suggestions are proposals with Accept / Dismiss; anything applied has Undo. Same rule the Slack proposals already follow.
- **Only when it matters.** A nudge fires because something is at stake (a routine at risk, a task slipping), not on a fixed timer. Each nudge type can be turned off, timed, and muted by quiet hours.
- **The journal is yours.** Serenity never writes, drafts or pre-fills journal entries. The most it does is remind you to add one.
- **Fewer, merged notifications.** Several things due at once arrive as one notification, not five.

## Where the work runs

The Mac is the device that is always on, so it does the thinking: planning, stand-up drafts, slipping checks, reading Slack/GitHub. It runs as a login item so this keeps working with no window open.

The iPhone receives results through the iCloud sync that already works (a synced change wakes the phone with a silent push; the background push mode was added on 2026-11-27) and turns them into local notifications. Time-based nudges that need no thinking (morning brief time, evening shutdown, routine times) are scheduled locally on each device as notifications are today.

Decided (2026-12-06): suggestions live as a JSON list in the iCloud key-value store, written only by the Mac; the iPhone records its answers under its own key, which the Mac folds in. Was the open question: suggestions that must appear on both devices need somewhere to live. Options: a new synced record kind (needs a CloudKit schema change and the pending Production deploy), or reuse what syncs today (task tags, iCloud key-value store). Decide before building the Suggested list.

---

## Phase 1: small edits

### 1. Routine nudges ✓ built
- **What:** "Gym: 2 of 3 this week, 2 days left." at the routine's time of day.
- **When:** only when the routine is at risk of missing its target this week (or not done today for daily routines), never as a daily alarm for routines already on track.
- **Actions:** Done, Skip today, Later.
- **Builds on:** the notification scheduler (written expecting habits as its second client), routine streaks and schedules, time of day on each routine.
- **Decided:** morning 8:00, afternoon 1 PM, evening 5:30 PM, anytime noon (not editable yet). An N-a-week routine nudges once it has one day of slack or less, and not once the target can't be met. Routines still nudge on quieter weekends.

### 2. Buttons on notifications ✓ built (Start on focus suggestions comes with item 6)
- **What:** Done, Tomorrow, Snooze 1 h on task notifications; Done / Skip on routines; Start on focus suggestions.
- **Why:** most nudges then never need the app opened.
- **Builds on:** existing due-task notifications; snooze tags already exist for tasks.
- **Decided:** a button press loads data if needed, writes, then waits for an iCloud pass (up to 20 s) before telling the system it is done. Move all to tomorrow follows up with an Undo notification. Not yet seen live on a device.

### 3. Morning brief notification ✓ built
- **What:** at a time you pick, the Today briefing sentence as a notification: "3 meetings, 2 tasks due, gym day. Free 10–12 for focus." Tap opens Today.
- **Builds on:** Today briefing sentence, calendar events, routines due today, the free-window finder from item 6 when it exists.
- **Decided:** 7:30 AM; skipped on a day with no meetings, tasks or routines; off on quieter weekends. The free window is the longest gap of an hour or more between 9:00 and 18:00.

### 4. Evening shutdown nudge ✓ built
- **What:** at 6 PM (editable), if the shutdown isn't done: "2 tasks left. Move them to tomorrow?" One button moves them; tapping opens the shutdown.
- **Builds on:** the evening shutdown and its done marker (already synced through iCloud key-value store).

### 5. Journal nudge ✓ built
- **What:** an evening reminder to add an entry if none was written today: "Anything worth noting about today?" Tap opens the journal composer, empty. Nothing is pre-filled.
- **When:** at a time you pick (9:30 PM), off by default.
- **Builds on:** journal entries' dates.

## Phase 2: proactive features

### 6. Focus time planned around your calendar ✓ built (blocks stay in Serenity)
- **What:** reads today's Google Calendar, finds the gaps, and proposes focus blocks for your top tasks: "Book 10:00–11:30 for Fix Known Lead tagging?" Book all with one tap, or adjust. Re-plans when a meeting moves into a booked block.
- **Shows:** ghost blocks on Today's plan with Book / Dismiss; a "Plan my day" action.
- **Builds on:** Today's plan (timed tasks, events, focus blocks laid out together), focus blocks, top three, goals linked to focus.
- **Decided:** blocks of 45–90 minutes kept 15 minutes clear of anything else, between 9:00 and 18:00, at most three, longest stretches first. Booked blocks stay in Serenity (Google write waits on a decision). Event end times and attendee counts are now kept as tags on each event, moved events refresh, and the Mac re-reads the calendar every 15 minutes. The 8:30 nudge carries Book; a booked block taps you at its start with Start / Not now.

### 7. Meeting follow-ups ✓ built
- **What:** when a calendar event ends: "Anything from Design sync?" Hold to talk (or type); the items become tasks linked to the meeting.
- **When:** only for meetings with other attendees; not for all-day events or blocks you made yourself. Muted during a running focus session.
- **Builds on:** calendar events, voice capture and AI sorting of a transcript into items.
- **Decided:** each task gets a `meeting-<event id>` tag and the note "From <meeting>". Only events with at least one other attendee and a known end; events imported before attendee counts were kept are skipped. Off by default; quiet on quieter weekends.

### 8. Stand-up ready before you need it ✓ built
- **What:** 15 minutes before your first meeting (or a set stand-up time), a notification: "Stand-up is ready." It opens the drafted stand-up from yesterday's finished tasks, GitHub and Slack.
- **Builds on:** the stand-up builder (already reads tasks, GitHub, Slack and marks inferred items).
- **Decided:** a meeting titled like a stand-up (stand-up, standup, daily scrum, daily sync), else the day's first timed meeting; 15 minutes before; skipped when the board has nothing to say. Open / Later (10 min). About 20 minutes before, the Mac pulls GitHub, Slack and the calendar. "Keep running at login" (Settings › Nudges, off by default) lets that happen with no window; turning on Stand-up ready offers to switch it on.

### 9. Suggested tasks from Slack and GitHub ✓ built
- **What:** one "Suggested" list on Today for things aimed at you: Slack asks (already proposed by the Slack sync into its review inbox) plus GitHub review requests and PRs assigned to you. Accept makes a task with a sensible due date; Dismiss teaches nothing for now.
- **Builds on:** Slack proposals and their review inbox, GitHub integration, the `/github` capture command's task drafting.
- **Decided:** both stay: Suggested shows Slack's new-task proposals, and an answer in either place settles both. GitHub (open review requests, and pull requests assigned to you that someone else opened) is polled by the Mac every 15 minutes with the existing token. At most 30 items, none older than two weeks. Accepting makes a task with the same id on any device, so it can't be made twice; Add task and Dismiss both have Undo.

### 10. Spotting things that are slipping ✓ built
- **What:** a task moved three or more times asks: split it, give it a focus block, or drop it? A goal behind pace mid-week suggests a catch-up block instead of only showing a red bar.
- **Builds on:** reschedule history (check what is recorded today), goal pace, the Wednesday check-in, item 6 for booking blocks.
- **Decided:** the move count comes from the due-date changes every task already logs (calendar events never count). Split it opens the task and rests the card for a week; Book 45 min takes the next free slot today or tomorrow; Drop it deletes with Undo. Goals behind pace show Wednesday to Friday with Book 30 min tonight (first free half hour 7–10 PM) or Not now (until Monday). Off by default; a nudge comes once, at 9:30 on the first day a task slips.

## Later

### 11. Health-aware days
- **What:** after a short night, a lighter plan ("You slept 5 h. Keep today to the top two?"); a finished Apple Watch workout ticks the gym routine.
- **Blocked on:** HealthKit capability in the iOS provisioning profile (needs enabling in Xcode). The gym work already handles ticking from a Watch workout.

### 12. Claude on a schedule
- **What:** a nightly "plan tomorrow" or Friday "tidy my inbox" run through the existing Claude connection that leaves a list of proposed changes to approve in the morning.
- **Builds on:** the Claude connector and its change log.
- **Questions:** what runs Claude unattended (Claude Code on a schedule, or a Claude Desktop scheduled task); cost.

---

## Settings: Nudges ✓ built

One Settings tab to control all of this: each nudge with an on/off switch and its time, quiet hours, weekends off, and "merge into one notification". Defaults should be quiet: routine nudges, morning brief and shutdown on; the rest off until turned on.

Built with a per-device "Show nudges on this Mac/iPhone" switch (not synced); everything else syncs through the iCloud key-value store. Work nudges get their rows as each is built.

## Suggested order

1. Phase 1 as one pass (items 1–5 + the Nudges settings).
2. Focus planned around the calendar (6), then meeting follow-ups (7).
3. Stand-up ready (8), suggested tasks (9), slipping (10).
4. Later items when their blockers clear.
