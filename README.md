# Monolith

Docs, tasks, recordings and a calendar in one connected workspace, with an AI that runs **entirely on your device**.

```bash
npm install
npm run dev   # http://localhost:5199
```

## What's in it

- **Notes** (Apple Notes-style): title/heading/body/monospace styles, checklists (move checked to bottom), tables, pictures and **file attachments** (paste, drag or `/File`; pictures are resized, every file is stored once on the device and opens or downloads from its card), freehand **sketch** blocks (pen, highlighter, eraser; pressure-sensitive), folders, #tags, pinning, gallery view, Recently Deleted, Markdown export.
- **Docs** (Slite-style): nested pages, emoji icons, `/` slash commands, Markdown shortcuts, table of contents, Markdown import/export.
- **Links**: type `[[` to link a doc to any doc or recording (or to a new doc by name). Every doc lists what links to it, its events, and related docs underneath. Links are plain Markdown links, so they survive files, backups and sync.
- **Tasks**: every checklist line from every doc in one place, sorted by the date written in the line ("essay draft by Friday"): Overdue, Today, Next 7 days, Later, No date. Check one off there and it's checked in its doc.
- **Lectures**: record or import audio → live captions → on-device Whisper transcript (click a line to jump in the audio) → AI study notes and flashcards.
- **Calendar**: week/month views, drag to create/move/resize, natural-language quick add ("calc review thu 4pm for 2h", "seminar every tuesday 1pm"), **repeating events** (daily, weekdays, weekly, every 2 weeks, monthly, yearly, with an end date; move or remove one date on its own), tasks with a date shown on their day, link events to docs or recordings, and optional **reminders** ten minutes before.
- **Nothing lost, nothing locked in**: every doc keeps its **earlier versions** (··· › Earlier versions) to read and restore; **Export everything** (Settings › Storage and files) writes a zip of Markdown files, pictures, recordings and an `.ics` calendar that any app can open; docs print or save as PDF.
- **Proactive help**: spots dates in your writing ("essay due Nov 14") and offers to schedule them, prompts you before/after classes, and the local model suggests what's missing from the page you're on.
- **⌘K** search everything · **⌘N** new note · **⌘J** assistant · **⌘\\** sidebar · **⌘,** settings · **?** all shortcuts
- **Right-click** notes, docs and folders for quick actions. Works on phones (bottom tabs, 3-day calendar) and installs as an app (Add to Home Screen / Install).

## Storage

Everything is saved in this browser (IndexedDB) by default. Use **Connect storage** (sidebar, the Create menu, or Settings → Storage) to keep **docs as Markdown files** somewhere you own:

| Source | How it saves | Setup |
| --- | --- | --- |
| **Folder on this computer** | Edits the `.md` files in place, autosaving as you type | Pick a folder (Chrome, Edge, Arc) |
| **GitHub repository** | Collects changes, then commits them together from the sidebar | **Continue with GitHub**, then pick a repo (or create one) and optionally a folder in it. Without one-click sign-in, a pre-filled token link is offered instead. |
| **Google Drive** | Autosaves into a folder named after the app in your Drive (`drive.file` scope, so it can't see your other files) | **Continue with Google** |

Folders in the source become nested docs. A leading `# Title` line becomes the doc title (otherwise the file name does, and renaming the doc renames the file). Front matter is kept as-is. If a file changes in two places, the doc shows **Keep mine / Use theirs**. Sketch blocks aren't available in file-backed docs because Markdown can't hold them.

Tokens stay in this browser and the app talks to GitHub and Google directly. The only server code swaps GitHub's sign-in code for a token, since GitHub requires a client secret for that step: `server/auth.ts`, served by the dev server and, on the hosted site, by Pages Functions (`functions/api/`).

### One-time setup for one-click sign-in

Copy `.env.example` to `.env.local` and fill in:

- `GITHUB_CLIENT_ID` / `GITHUB_CLIENT_SECRET`: from a [GitHub OAuth App](https://github.com/settings/applications/new) with callback URL `<your origin>/oauth/github.html`.
- `GOOGLE_CLIENT_ID`: from a Google OAuth client of type *Web application* with your origin as an authorized JavaScript origin, plus the Drive API enabled.

Restart `npm run dev` after editing it. If these are missing, the dialog falls back to pasting a token (GitHub) or a client ID (Google).

## Name

The product name lives in `src/brand.ts`.

## Local AI

- **Language model**: **Fast** Qwen 3.5 0.8B through [WebLLM](https://github.com/mlc-ai/web-llm); **Default** Gemma 4 E2B and **Enhanced** Gemma 4 E4B through Google's [LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM), each in a Web Worker on WebGPU. Monolith picks the engine and falls back to WebLLM models if LiteRT-LM can't start on a device. Firefox without WebLLM, and browsers with no WebGPU, use [Transformers.js](https://github.com/huggingface/transformers.js) (Qwen 3 0.6B, LFM 2 1.2B). Models download once and are kept in the browser (Gemma in the site's private storage), so they work offline. (iPhone and iPad run LFM 3 1.7B as Default, through MLX.)
- **Speech-to-text**: Moonshine Base (fast, English) or Whisper Large v3 Turbo (most accurate) via [Transformers.js](https://github.com/huggingface/transformers.js), WebGPU with WASM fallback.
- **Downloads pick up where they stopped.** A Gemma or EmbeddingGemma download that's interrupted (Wi-Fi drops, the laptop sleeps, the tab closes) keeps what arrived and asks only for the rest next time. Before starting, Monolith checks the browser has room and says so plainly if it doesn't.
- **Nothing to install.** Monolith downloads, caches and runs every model itself; there's no separate AI app to set up.

Needs a WebGPU browser for the in-browser model: Chrome, Edge, Arc, or Safari 26+.

All data is stored locally in IndexedDB.

## Offline

Fonts are bundled, so the app makes no third-party requests on load. When a Gemma model first starts, LiteRT-LM's runtime (an exact version) comes from the jsDelivr CDN, because its files are larger than Cloudflare Pages allows; the service worker keeps it for offline use. The production build (`npm run build && npm run preview`) registers a service worker that caches the app, so it opens without a network after the first visit. The dev server doesn't, to keep hot reload working.

## Phone sync

Your iPhone is the hub, and linking it is how you sign in. A browser with no linked phone opens on **Sign in with your phone**: scan the code with the iPhone camera, or in Monolith → Settings → Link a computer, and check both screens show the same six digits. There's no account or password. Notes, docs, lectures (transcripts), events and tasks then sync both ways, newest edit wins. Unlinking the last phone signs the browser out (its work stays in the browser).

Devices never connect to each other directly. Each opens an outgoing connection to a small relay, so they work on any network: no shared Wi‑Fi, VPN or port forwarding. Everything is end-to-end encrypted (P-256 key exchange from the QR code, AES-GCM). The relay forwards sealed messages. When the phone is offline, edits made in the browser wait in the relay's **cloud cache** (Cloudflare D1, 20 MB per linked browser, still sealed: Cloudflare can't read them). When the phone comes back it gets them first, saves them, and confirms, and the cache deletes them. Anything not collected in 30 days is dropped.

- **Hosted relay:** `relay/` is a Cloudflare Worker (free plan is enough). Deploy it once with `cd relay && npm install && npx wrangler login && npm run deploy`, check it with `npm run smoke -- <url>`, then put the URL in `.env.local` as `VITE_RELAY_URL=https://monolith-relay.<you>.workers.dev`. Step-by-step setup and options are in [relay/README.md](relay/README.md).
- **Development:** without `VITE_RELAY_URL`, the dev server's built-in relay (`server/relay.ts`) is used. Only a simulator on this Mac can reach it; open the pairing link in the simulator with `xcrun simctl openurl booted '<link>'`.
- **Sync mode** (iPhone Settings): keeps the app open, dimmed and locked with Face ID, so linked computers stay in sync overnight while it charges.

## iPhone, iPad and Apple Watch

Native SwiftUI apps live in `apple/`. The Xcode project is generated from `apple/project.yml`:

```bash
cd apple && xcodegen generate && open Monolith.xcodeproj
```

Set your team under Signing & Capabilities for both targets. Requires iOS 26.1 / watchOS 26.

- **iPhone**: Today, Notes, Lectures, Docs, Calendar and Search tabs (Liquid Glass tab bar). Lectures record and transcribe live on device; study notes and "plan my day" use Apple's on-device model (Apple Intelligence). Data is stored with SwiftData.
- **iPad**: sidebar, list and editor side by side; a week calendar grid (tap a slot to add an event); Apple Pencil sketching in notes; keyboard shortcuts (⌘N note, ⌥⌘N doc, ⇧⌘R record, ⇧⌘E event, ⌘K search). The same layout appears in any wide window, including iPhone landscape on Plus/Max models.
- **Watch**: today's agenda from the phone, a record button (the phone transcribes it) and dictated quick notes.
- **Editor**: notes and docs show formatted text only, never Markdown symbols. Type shortcuts as you would on the web (`# `, `- `, `[] `, `1. `, `> `, ```` ``` ````, `---`, `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`) and they turn into formatting as you type; or use the keyboard bar (checklist, bullets, and **Aa** for styles, links, indent and inserts). Return continues a list, Return on an empty item ends it, Delete at the start of a line joins it to the one above. Notes are still stored and synced as Markdown.
