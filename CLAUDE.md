# Monolith: working notes for Claude

Monolith (folder still named `socratic/`, repo github.com/nicosbrooks/Monolith) is a personal workspace: docs, tasks, calendar, recordings and an on-device assistant.

- **Web** is React + Vite in `src/`.
- **iPhone, iPad and Watch** are SwiftUI in `apple/` (XcodeGen; project `apple/Monolith.xcodeproj`, scheme `Monolith`).
- **Sync relay** is a Cloudflare Worker in `relay/`, with a D1 cloud cache.

Read these before starting:
- **[HANDOFF.md](HANDOFF.md):** history, what's verified and what isn't, open follow-ups.
- **[DESIGN.md](DESIGN.md):** the UI foundations.

## Ground rules
- **Real data.** On the owner's Mac, `localhost:5199` holds real notes and recordings. Never write to it, including through a second `store.ts` instance in a browser preview (after hot reload, `import('/src/store.ts')` can give a fresh copy that saves over real data). Test on port 5210 (launch config `monolith-test`) or a throwaway origin such as `x.localhost:5210`. Drive the UI with clicks and keys, and keep injected scripts read-only.
- **Accounts and deploys.** Never log in to anything or enter credentials. `wrangler login`, deploys and D1 migrations are the owner's to run.
- **Dependencies.** Pin new dependencies to exact versions at least two weeks old.
- **Code style.** Single quotes, no semicolons, long lines. There's no Prettier config, so don't run Prettier with its defaults.
- **Commits.** Commit only when asked.
- **Checks.**
  - Web: `npm run check` (types, oxlint, unit tests) and `npx playwright test`. Playwright runs against `vite preview` on :5220, with a fresh origin per test.
  - Relay: `cd relay && npx tsc --noEmit`, and `npm run smoke -- <url>` against `npm run dev` or the deployed relay.
- **Report honestly.** Say what was verified (simulator, browser, tests) and what wasn't. A successful build isn't a verified feature.

## Product direction
- **Capture and recall (decided Nov 22 2026; read [PRODUCT.md](PRODUCT.md)).** "Monolith remembers your day, privately." Capture on the phone, extract with sources, then recall with citations. Judge every change by how much it strengthens that loop.
  - Nothing is being removed. Features are core, supporting, or parked (see PRODUCT.md). Don't spend effort on parked areas (folder/GitHub/Drive storage, extra model engines, the Watch app) unless asked.
- **The phone is the hub.**
  - The website opens on "Sign in with your phone", a QR pairing (`src/components/SignIn.tsx`). There are no accounts or passwords, and email sign-in was dropped for now.
  - Edits made in the browser while the phone is offline wait, sealed with the pairing key, in the relay's D1 cloud cache: 20 MB per pairing, 30 days. The phone collects them, applies them and acknowledges them, and they're deleted.
  - Protocol: see `relay/README.md`.
- **Ownership and privacy are the product.** Everything between devices is end-to-end encrypted. Each pairing has its own room, derived from the key, and both screens show a check code.
- **Keep the native iOS app,** and bring it up to the web's features and feel.
- **Later:** Google Drive / GitHub storage, and a paid hosted sync.
- **The assistant is flexible, not rigid.** Offer entry points into conversation (suggested questions built from real data), not one-shot features like "Plan my day". Proactive suggestions are fine when they cite their exact source (doc title + quoted line) and offer two clear, undoable choices.

## Design taste (details in DESIGN.md; update it whenever a pattern settles)
- **Overall feel:** calm, dark-first, monochrome, with the Expo dashboard and Slite as references.
  - Colour carries meaning only: red while recording, the calendar's colours, status.
  - No purple, no glows, no sparkle ✨ icons (they "read too AI").
  - Label the assistant with words.
- **Personal workspace:** themes with soft gradient washes, an accent colour, and panels people can hold and drag. Dark is the default.
- **No clutter:**
  - One control per action per screen; secondary actions go in a ⋯ menu.
  - Never show raw Markdown anywhere.
  - Popups, toasts and buttons need clear contrast (no see-through glass).
  - Never show the same thing twice.
- **Notifications** are pills that come in from the top right. One at a time, never stacked, and never covering a control.
- **Desktop web is a flexible workspace:**
  - Dense sizing: ~34px rows, 12px radii.
  - A sidebar that expands in place on hover.
  - Panels that scroll inside, resize and fold.
  - No big fixed cards.
- **Every action and sub-action gets equal thought:**
  - Long-press and right-click menus on rows.
  - Clear dialog wording with a consequence line ("Delete this doc forever?" / "This can't be undone.").
  - Every removal asks first or offers Undo.
  - Disabled states on dialog buttons.
- **iPhone layout:**
  - Match the web's look.
  - Claude-app-style layout: ☰ drawer, a few bottom tabs, a composer.
  - At most one card per screen and never a box inside a box.
  - At most two title-bar buttons, and one line per menu item.
  - No dividing lines.
- **iPhone feel:**
  - Haptics through `Haptics`.
  - Icons follow the web's lucide set.
  - It should feel dynamic: content that adapts to the moment, sections people can rearrange, one smart capture field.
- **iOS UI work:**
  - Walk real tasks in the simulator before reporting: long-press rows, open every dialog.
  - The owner has disliked iOS passes before, so show screenshots and ask before big visual changes.

## Running it
- **Web dev server:** `npm run dev` (:5199).
- **Relay:**
  - Without `VITE_RELAY_URL`, the dev server's built-in relay (`server/relay.ts`) is used. It keeps the cloud cache in memory.
  - To use the deployed relay, `cp .env.example .env.local`, which sets `VITE_RELAY_URL` to it.
  - Local Worker: `npm run relay:dev` on :8787, with a local D1.
- **iOS:**
  - `cd apple && xcodebuild -project Monolith.xcodeproj -scheme Monolith -destination 'generic/platform=iOS Simulator' build`.
  - MLX models don't run in the Simulator.
- **Not in git (too large, or private):**
  - `models/`: about 15 GB of model weights and training data, regenerated by `training/`.
  - `screenshots-*`, and build and test output.
