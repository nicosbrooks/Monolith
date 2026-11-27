# Monolith: what it is

**Monolith remembers your day, privately.**

Capture what happens as it happens: a meeting, a lecture, a call, a thought, a date. Monolith turns it into something you can use: a transcript, the decisions, tasks and dates, each pointing back to the line it came from. Later you ask, and it answers from your own captures, quoting them. All of this happens on your devices. Nothing is readable by anyone else, us included.

Decided Nov 22 2026. Read this before choosing what to build next.

## The loop
1. **Capture.** On the phone, in under 2 seconds: record, type, or speak. The phone is the hub because it's always with you and it has a microphone.
2. **Understand.** On the device: transcribe, then pull out decisions, tasks, dates and people. Every extracted item quotes its source line and offers two undoable choices (add it / dismiss it).
3. **Recall.** Ask in plain words ("what did Sam say about the budget?", "what's due this week from class?"). The answer cites the capture, with the quote and a timestamp you can jump to.

Every feature is judged by how much it strengthens this loop.

## Who it's for first
People whose day is full of things said out loud that they need later: students in lectures, people in meetings, anyone who calls and plans. The lecture use case (Monolith began as Socratic) is the sharpest first audience. Meetings are the next.

## Why Monolith and not the big apps
- **Private by construction:** on-device models, end-to-end encryption between devices, no accounts. Recording conversations is only comfortable when nobody else can hear them.
- **One memory:** recordings, notes, tasks and the calendar live together, so recall can join them ("the exam date from Tuesday's lecture" lands on the calendar with its source).
- **Phone first, big screen second:** the web is where you review, edit and write at length.

## What stays, and how it fits
Nothing is being removed. Features are now either **core** (where effort goes) or **supporting** (kept working, polished only when it helps the loop; no new scope).

| Area | Role | How it serves the loop |
|---|---|---|
| Recordings (capture, live transcription) | Core | The main way things come in |
| Assistant: extraction with sources | Core | Turns captures into tasks, dates and decisions |
| Assistant: recall with citations | Core | The payoff; must be reliable on small models |
| Phone capture (record, type, speak) | Core | Speed here decides whether people capture at all |
| Home | Core | Becomes "what you captured, what needs you, what's next" |
| Tasks, Calendar | Supporting | Where extracted items land, each linked back to its source |
| Docs and the editor | Supporting | Notes, and writing up what you captured |
| Pairing, relay, sealed cloud cache | Supporting | The plumbing that keeps it private |
| Files and attachments | Supporting | Kept as is; no new file platform work for now |
| Folder, GitHub and Drive storage | Parked | Kept working; no new work until the loop is proven |
| Extra model engines and tiers | Parked | One well-tested model per platform is the goal |
| Watch app | Parked | Revisit as a capture button once phone capture is great |
| Themes and personalization | Supporting | Kept; not a priority |

"Parked" means kept, not deleted. Revisit after the milestones below.

## Milestones
1. **Live in it.** Get the iPhone app on a real device (TestFlight). Use it daily for a week. Write down every time you reached for another app, and why.
2. **Capture is instant.** One tap from the lock screen or Home to recording; a typed or spoken capture lands without picking a place.
3. **Extraction you trust.** After a recording: decisions, tasks and dates, each with its quote and timestamp, offered as add / dismiss. Accepted items keep a link back to the moment.
4. **Recall you trust.** A small eval set of real questions over real captures, run on each platform's model. Every answer cites; "I couldn't find that" beats a guess.
5. **Home tells the story.** Today's captures, what needs you (unreviewed extractions, due tasks), what's next (the next event, with "Prepare recording" for classes and meetings).
6. **Then** reconsider the parked areas against what week 1 taught.

## Wording
Say "recording", "capture" and "remember", not "AI". The assistant is labelled with words, quotes its sources, and never acts without an undoable choice. Recording notes are "notes", not "study notes", so meetings fit too.

## What exists today (Nov 22)
- Recordings: live on-device transcription (web and iOS), "Write study notes" with a To do section, and "Prepare recording" suggestions from calendar classes.
- Recall: the assistant's context already includes transcript segments (`src/ai/context.ts`).
- Done Nov 22 (web): tasks and dates found in a recording, each quoted with its timestamp, offered as Add / Dismiss; tasks link back to the moment. Not yet on iOS.
- Gaps: answers don't link to timestamps; there's no recall eval; capture still means choosing a place first; nothing has been used daily on a real phone.
