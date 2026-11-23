# Monolith design foundations

The rules every screen is built from, on web (`src/`) and iOS (`apple/iOS/`). Started Nov 15 2026 with the Home rework; add to it whenever a new pattern is settled. If a screen disagrees with this file, the screen is wrong, or this file needs a deliberate update.

Status of each area is in [Coverage](#coverage) at the end: not every screen follows all of this yet.

## Principles

1. **Calm and nearly monochrome.** Black, white and warm greys. No brand colour and no glows. Gradients are light, not colour: a small lightness shift that makes a surface look lit from above, and a faint cool and warm wash of ambient light behind the page (see [Surfaces](#surfaces)).
2. **Colour only where it means something.** Red while recording, blue for calendar time, green/red for status, and an event's own colour as a dot.
3. **AI first, in one place.** On Home the assistant speaks from a single card at the top. It says what it found, when, and exactly where (doc title plus the quoted line), then offers two labelled choices.
4. **One control per action per screen.** Secondary actions go in a ··· or right-click menu. Before adding a button, check the action isn't already on that screen.
5. **Nothing shown twice.** If the assistant is asking about a task, that task is not also listed under Tasks.
6. **Every action can be taken back.** Deletes, checks, adds and dismissals show a notification with Undo. Only "delete forever" asks first, with a consequence line ("This can't be undone.").
7. **No dividing lines.** Space, soft fills and a hover or press wash separate things. A surface's lit top edge is a highlight, not a line.
8. **About five, then the rest elsewhere, on phones.** Lists on a phone's Home show 5 items, then "See all". On a computer each Home panel scrolls inside itself instead.
9. **No visible plumbing.** Raw Markdown never appears. Counts and search appear only when there is something to count or search.
10. **No "AI" decoration.** No sparkles (✨) anywhere. The assistant is labelled with words, and actions get an icon for what they do: a pen to write notes, a lightbulb for insights. **The assistant itself is the Monolith mark** (the app icon in one colour: a rounded tile with the slab cut out; `MonolithIcon` on web, `Icon.mark` / `MarkIcon` on iOS) on the Ask chip, the minimised chat pill and beside "Thinking", where it breathes while an answer is worked out.
11. **Same product on every device.** iOS uses the web's icons, menu order and wording, done the native way.

12. **One connected workspace.** Docs, tasks, recordings and the calendar are views of the same things, tied together by links. A task is its own record (it can name a doc it goes with); a checklist in a doc is part of that doc and stays there. A link is an ordinary link. Nothing is copied into a second place.

## Identity

Monolith is monochrome and uses the system typeface, so what makes it recognisable is the **slab** and how the app speaks.

- **The mark** is an upright slab, 4 wide to 9 tall, with softly rounded corners (`Logo` in `Sidebar.tsx`, `public/favicon.svg`). Always the text colour on the page colour. Never tinted, tilted, outlined or animated into another shape.
- **The slab marks where you are.** The current section in Settings carries a 3×14px slab at its left edge on top of the soft fill.
- **The slab is the waiting sign.** While the assistant works, one small slab breathes beside the words that say what it's doing (`.slab-wait`). No dots, no spinners for the assistant.
- **Titles go through one token**, `--font-display` (page titles, doc titles, headings in docs, setup). It is set to the system sans. Changing the app's display face is one line in `src/soft.css`; don't hard-code a family on a title.
- Names for places are plain nouns in this order everywhere: **Home, Tasks, Docs, Recordings, Calendar**.

## Colour

Web tokens are CSS variables; the current values are set in `src/soft.css` (it loads last). iOS equivalents are in `apple/iOS/Theme.swift`.

| Role | Web token | Dark | Light | iOS |
|---|---|---|---|---|
| Page | `--bg` | `#0f0f0e` | `#f4f3f0` | `Theme.paper` (true black in dark) |
| Card on the page | `--card` | `#191918` | `#ffffff` | `Theme.card` |
| Row hover / soft fill | `--card-hover` | white 6% | black 4.5% | `Theme.wash` (press) |
| Popup surface | `--raised` | `#252523` | `#ffffff` | `Theme.raised` |
| Popup edge | `--raised-edge` | white 11% | black 10% | `Theme.rule` |
| Fill inside a popup | `--raised-fill` / `--raised-fill-2` | white 7% / 12% | black 5% / 9% | |
| Button | `--btn` / `--btn-hover` | `#2a2a28` / `#353533` | `#e6e5e0` / `#dad9d3` | |
| Text | `--text` | `#eeedea` | `#1d1d1b` | `.primary` |
| Secondary text | `--text-2` | `#b9b8b3` | `#5f5e59` | `.secondary` |
| Faint text (times, sources) | `--text-3` | `#94938e` | `#8a8983` | |
| Status | `--ok` `--info` `--danger` | `#7fd69e` `#86b3ff` `#ff7a70` | `#2f9e62` `#2f6fdb` `#d4483f` | `Theme.local`, `Theme.time` |

- Primary buttons are the text colour with the page colour as the label (white on dark, near-black on light), as a flat fill (`--btn-primary-grad` is a solid colour).
- Anything that pops up (menu, dialog, palette, Ask bar options, conversation, notification) uses the frosted `--glass` layer: about 90% opaque in both themes, blurred, with a hairline edge and one soft shadow, over a dark scrim. It is always the most opaque layer on screen, so text on it keeps full contrast. With glass off (the `glass` setting, or the OS asks for reduced transparency) it falls back to the solid `--raised` surface.
- Glass tokens (`--glass`, `--glass-sheen`, `--glass-filter`, `--ambient-a/b`) live in `src/theme.css`; panel and button tokens (`--panel`, `--panel-edge`, `--btn-grad`, `--btn-edge`) live in `src/soft.css`.

## Type

One typeface: the system sans (`--font`), with JetBrains Mono only for code.

| Use | Size / weight |
|---|---|
| Page title (Home greeting) | 30px / 650, tracking -0.028em (26px on phones) |
| Card headline (assistant) | 19px / 600 |
| Empty-state title | 17px / 600 |
| Row and body text | 15px |
| Supporting text | 14–15px, `--text-2` |
| Section label | 13.5px / 550, `--text-2`, sentence case |
| Meta (times, source doc) | 13px, `--text-3`, tabular numbers |

No uppercase labels and no mono labels.

## Shape and space

| Thing | Value |
|---|---|
| Card radius | 22px (assistant card 24px) |
| Row radius inside a card | 16px |
| Chip / source block radius | 14px |
| Buttons, inputs like the Ask bar, notifications | full pill |
| Popups (menu, dialog, palette) | 18px |
| Row height | 48px minimum (44px for "Show all") |
| Card inner padding | 6px around rows; 20–22px for the assistant card |
| Gap between sections | 30px |
| Content column | 728px max, centred, 24px side padding (14px on phones) |
| Bottom clearance for the Ask bar | 132px (110px on phones) |

Cards have no border. A card is a flat fill with a hairline edge (`--panel`, `--panel-edge`): no gradient, no shadow, no lift on hover. Toolbar actions in a page header (listen, favourite, ···) are 34px round chips on `--btn-grad`.

### iOS spacing (`Space` in `apple/iOS/Theme.swift`)
iPhone screens felt cramped at web sizes, so iOS runs a little roomier. Use the tokens, not new numbers.

| Token | Value | Use |
|---|---|---|
| `Space.page` | 20pt | side padding of a screen |
| `Space.section` | 32pt | gap between sections |
| `Space.card` | 18pt | inner padding of a card |
| `Space.row` | 48pt | minimum row height in cards and lists |

### iPhone: composer-first, like Claude (Nov 22; replaces the tabs below where they disagree)
The user chose a Claude-style phone over a doc-first one: clean, capable, no boxes.
- **No tab bar.** Home, Tasks, Docs and Calendar are the first four rows of the ☰ drawer; the one on show has a soft fill (`Drawer.place` in `MonolithApp.swift`). All four stay alive behind one another, so each keeps its scroll and what's pushed. A recording in progress floats as a glass strip at the foot of Tasks, Docs and Calendar, and sits just above the composer on Home.
- **Home's composer is the main control**: the only thing at the foot of Home.
- **Plain groups, not boxes.** On iPhone a `Panel` is a grey heading and rows straight on the page (`plainPanels`, set by `PhoneRoot`); iPad keeps the boxed panels. The Now card and a suggestion are the only cards (one card per screen).
- **Lists, not card grids.** Home's Recent is four rows (icon, name, time). Docs on iPhone is one row per doc (icon, name, one line of words, time); Cards/List is iPad-only.
- **Nothing clipped**: the page's rounded mask reaches past the safe area, so nothing at the foot is cut off.
- **Nothing shows through the foot** (Nov 22): the composer, the minimised chat pill, the recording strip and the composer's chips are solid (`Theme.raised` plus one `Theme.rule` hairline), not glass, and the page fades to the paper colour behind them.
- **Home's card covers the rest of today**: "Now · 40 min left", "Next · in 25 min", or "Later today · 3:00 PM". That event leaves the Calendar list below, so it never shows twice.
- **Suggested questions** appear above the composer only while it's focused and empty: up to three, built from what's there (Summarize the latest recording with words, What's due this week? when tasks are open, What's on tomorrow? when there's an event, Quiz me on a long doc). Each carries the Monolith mark; a tap asks, with that doc as the chat's context.
- **Reminders**: + › Reminder is "Remind me to…" plus a date and time (an hour from now, or the time the words say). It's a timed task; alerts are kept in step with open timed tasks (`Reminders.sync`), and notification permission is asked on the first reminder, never at launch.
- **Calendar**: the week strip sits on the page (no box), with a dot per day in the events' colours. Below it, the chosen day and then each later day of the week that has something on, under plain "Today · Sunday" headings. Rows show start/end in a narrow column, a bar in the event's colour, the title and its place (or calendar). Past events fade. The layers button opens **Calendars** (a sheet): Monolith's own, the iPhone's with a toggle each, New calendar, Subscribe by link.
- **Docs on iPhone** are grouped by when they were last touched (Today, Yesterday, This week, This month, Earlier); headings show only when there's more than one group.
- **Task editor** is a page, not a settings form: the check and title at the top, Due as one-tap chips (Today, Tomorrow, Next week, No date, Pick…) with an "At a time" switch, "Goes with" a doc, Notes. Delete sits in ⋯.
