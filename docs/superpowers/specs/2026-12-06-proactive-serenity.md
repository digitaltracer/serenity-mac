# Proactive Serenity

**Goal:** Serenity comes to you at the right moment with something already prepared, instead of waiting to be opened. Today the only thing that reaches out is the due-task notification; the briefing, stand-up, weekly review and shutdown all wait for you.

**Design canvas:** https://claude.ai/artifact/5ssFWCWL8FRvBdB2G7U2xG

Status: ideas agreed on 2026-12-06, nothing built. This file is the place to plan them further.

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

Open question: suggestions that must appear on both devices need somewhere to live. Options: a new synced record kind (needs a CloudKit schema change and the pending Production deploy), or reuse what syncs today (task tags, iCloud key-value store). Decide before building the Suggested list.

---

## Phase 1: small edits

### 1. Routine nudges
- **What:** "Gym: 2 of 3 this week, 2 days left." at the routine's time of day.
- **When:** only when the routine is at risk of missing its target this week (or not done today for daily routines), never as a daily alarm for routines already on track.
- **Actions:** Done, Skip today, Later.
- **Builds on:** the notification scheduler (written expecting habits as its second client), routine streaks and schedules, time of day on each routine.
- **Questions:** what clock time does each time-of-day mean (morning 8:00? editable?); quiet on weekends?

### 2. Buttons on notifications
- **What:** Done, Tomorrow, Snooze 1 h on task notifications; Done / Skip on routines; Start on focus suggestions.
- **Why:** most nudges then never need the app opened.
- **Builds on:** existing due-task notifications; snooze tags already exist for tasks.
- **Questions:** notification actions run with the app in the background; check each action's write reaches iCloud before the app is suspended.

### 3. Morning brief notification
- **What:** at a time you pick, the Today briefing sentence as a notification: "3 meetings, 2 tasks due, gym day. Free 10–12 for focus." Tap opens Today.
- **Builds on:** Today briefing sentence, calendar events, routines due today, the free-window finder from item 6 when it exists.
- **Questions:** default time; skip on days with nothing on?

### 4. Evening shutdown nudge
- **What:** at 6 PM (editable), if the shutdown isn't done: "2 tasks left. Move them to tomorrow?" One button moves them; tapping opens the shutdown.
- **Builds on:** the evening shutdown and its done marker (already synced through iCloud key-value store).

### 5. Journal nudge
- **What:** an evening reminder to add an entry if none was written today: "Anything worth noting about today?" Tap opens the journal composer, empty. Nothing is pre-filled.
- **When:** after the shutdown, or at a time you pick; off by default or on? (decide).
- **Builds on:** journal entries' dates.

## Phase 2: proactive features

### 6. Focus time planned around your calendar
- **What:** reads today's Google Calendar, finds the gaps, and proposes focus blocks for your top tasks: "Book 10:00–11:30 for Fix Known Lead tagging?" Book all with one tap, or adjust. Re-plans when a meeting moves into a booked block.
- **Shows:** ghost blocks on Today's plan with Book / Dismiss; a "Plan my day" action.
- **Builds on:** Today's plan (timed tasks, events, focus blocks laid out together), focus blocks, top three, goals linked to focus.
- **Questions:** minimum block length; working hours; whether booked blocks are written to Google Calendar too (needs write scope) or stay in Serenity.

### 7. Meeting follow-ups
- **What:** when a calendar event ends: "Anything from Design sync?" Hold to talk (or type); the items become tasks linked to the meeting.
- **When:** only for meetings with other attendees; not for all-day events or blocks you made yourself. Muted during a running focus session.
- **Builds on:** calendar events, voice capture and AI sorting of a transcript into items.
- **Questions:** how to link a task to an event (tag or note) without a schema change.

### 8. Stand-up ready before you need it
- **What:** 15 minutes before your first meeting (or a set stand-up time), a notification: "Stand-up is ready." It opens the drafted stand-up from yesterday's finished tasks, GitHub and Slack.
- **Builds on:** the stand-up builder (already reads tasks, GitHub, Slack and marks inferred items).
- **Questions:** which meeting counts as the stand-up (a title match, or a set time).

### 9. Suggested tasks from Slack and GitHub
- **What:** one "Suggested" list on Today for things aimed at you: Slack asks (already proposed by the Slack sync into its review inbox) plus GitHub review requests and PRs assigned to you. Accept makes a task with a sensible due date; Dismiss teaches nothing for now.
- **Builds on:** Slack proposals and their review inbox, GitHub integration, the `/github` capture command's task drafting.
- **Questions:** merge the Slack inbox into this list or keep both; how often to poll GitHub.

### 10. Spotting things that are slipping
- **What:** a task moved three or more times asks: split it, give it a focus block, or drop it? A goal behind pace mid-week suggests a catch-up block instead of only showing a red bar.
- **Builds on:** reschedule history (check what is recorded today), goal pace, the Wednesday check-in, item 6 for booking blocks.
- **Questions:** where the move count comes from if it isn't stored yet.

## Later

### 11. Health-aware days
- **What:** after a short night, a lighter plan ("You slept 5 h. Keep today to the top two?"); a finished Apple Watch workout ticks the gym routine.
- **Blocked on:** HealthKit capability in the iOS provisioning profile (needs enabling in Xcode). The gym work already handles ticking from a Watch workout.

### 12. Claude on a schedule
- **What:** a nightly "plan tomorrow" or Friday "tidy my inbox" run through the existing Claude connection that leaves a list of proposed changes to approve in the morning.
- **Builds on:** the Claude connector and its change log.
- **Questions:** what runs Claude unattended (Claude Code on a schedule, or a Claude Desktop scheduled task); cost.

---

## Settings: Nudges

One Settings tab to control all of this: each nudge with an on/off switch and its time, quiet hours, weekends off, and "merge into one notification". Defaults should be quiet: routine nudges, morning brief and shutdown on; the rest off until turned on.

## Suggested order

1. Phase 1 as one pass (items 1–5 + the Nudges settings).
2. Focus planned around the calendar (6), then meeting follow-ups (7).
3. Stand-up ready (8), suggested tasks (9), slipping (10).
4. Later items when their blockers clear.
