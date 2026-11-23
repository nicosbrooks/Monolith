# Monolith sync relay

A small Cloudflare Worker that passes end-to-end encrypted messages between your linked devices (the iPhone and
any browsers paired with it). Devices only ever open outgoing connections to it, so sync works on any network.

Putting Monolith online for other people? Follow [DEPLOY.md](DEPLOY.md): Cloudflare Pages, your own domain, a
staging relay, costs and keeping people's data apart.

It can't read anything: devices encrypt with a key agreed through the pairing QR code. The only thing it keeps is the
**cloud cache**: edits a browser made while the phone was offline, still sealed, until the phone collects them (see below). The free Workers plan is plenty for personal use.

## Set up (about five minutes)

You need Node 22 or newer and a free Cloudflare account.

1. Install:

   ```bash
   cd relay && npm install
   ```

2. Sign in to Cloudflare. This opens your browser:

   ```bash
   npx wrangler login
   ```

3. Create the cloud cache (a D1 database; the free plan is plenty) and its table:

   ```bash
   npx wrangler d1 create monolith-cache
   ```

   Copy the `database_id` it prints into `wrangler.toml` (the `[[d1_databases]]` block, replacing the zeros). Then:

   ```bash
   npx wrangler d1 migrations apply monolith-cache --remote
   ```

   Local `npm run dev` uses a local copy and needs neither step.

4. Deploy:

   ```bash
   npm run deploy
   ```

   Wrangler prints the address, something like `https://monolith-relay.<your-subdomain>.workers.dev`. The first
   time, it may ask you to pick a workers.dev subdomain.

5. Check it works. Two test devices join a room and swap messages:

   ```bash
   npm run smoke -- https://monolith-relay.<your-subdomain>.workers.dev
   ```

6. Point the web app at it. In the project root, create or edit `.env.local`:

   ```
   VITE_RELAY_URL=https://monolith-relay.<your-subdomain>.workers.dev
   ```

   Restart the dev server (or rebuild). Pair again from the web app's phone icon; the QR code carries the relay
   address, so the iPhone needs no setup.

## Options

All in `wrangler.toml`. Run `npm run deploy` again after changing anything.

- **Lock it to your site.** `ALLOWED_ORIGINS` lists the origins browsers may connect from, comma-separated, e.g.
  `"https://monolith.example.com,http://localhost:5199"`. Empty means any origin. The iPhone app isn't affected.
- **Your own domain.** Uncomment the `routes` line and set the hostname. The domain has to be on your Cloudflare
  account already. You can then set `workers_dev = false`.

## Day to day

| Command | What it does |
| --- | --- |
| `npm run dev` | Runs the relay locally at `http://localhost:8787` |
| `npm run smoke` | Tests the local relay (add `-- <url>` to test a deployed one) |
| `npm run tail` | Live logs from the deployed relay |
| `npm run check` | Type-checks the worker |

Logs also show in the Cloudflare dashboard under Workers → monolith-relay → Logs.

## How it works

- `wss://<relay>/relay?room=<id>`: devices that share a room id see each other. Two kinds of room: the one in the
  pairing QR code (random, used once for the handshake, then left), and the pairing's own room, which each device
  works out from the key they agreed (HKDF, `socratic/link/room/v1`). The relay sees nothing that ties the two
  together except timing, and someone who saw or photographed the QR code can't find the second one.
- Every frame a device sends goes to the other devices in the room, untouched. When a device joins or leaves,
  everyone gets `{"relay":"peers","n":<count>}`. `ping` gets `pong`.
- **The cloud cache** (D1 table `held`, `migrations/0001_held.sql`). A browser whose phone is offline sends
  `{"hold":"<sealed>","k":"<tag>"}`, one per record. `k` is a hash the relay can't reverse, so a newer edit of the same
  record replaces the older one. It answers `{"relay":"kept","k":…,"ok":true}`, or `ok:false` with `why` `"full"`
  (over 20 MB for this pairing) or `"big"` (one record over D1's 2 MB row limit; it syncs live instead). A device
  joining a room gets every held frame first, as `{"c":…,"held":<id>}`, before it hears who's here. The phone
  answers `{"took":<id>}` once they're saved, and the relay deletes them. Everyone gets
  `{"relay":"held","n":…,"bytes":…,"max":…}` when the cache changes. A daily cron drops anything older than 30 days.
  Free plan: 5 GB and 100,000 row writes a day (about two per edit while the phone is away).
- `https://<relay>/health` returns `{ "ok": true }` for uptime checks.
- Each room is one Durable Object, so a pair's connections meet in one place wherever each device is. Limits: 8
  devices per room, 8 MB per message, and per connection 600 messages or 96 MB in any 10 seconds. A device over that
  is disconnected with close code 1008 ("too fast") and reconnects on its own; normal sync, file transfers and
  streamed answers stay well under it.
- `/ics` (calendar subscriptions) follows at most 4 redirects, and checks every hop is https and not a private address.

What the relay can and can't see: every message between devices is sealed (AES-256-GCM, with a key agreed through the
pairing QR code that never reaches the relay). Inside the seal each message carries the sender's random device id
and a number that only goes up, so the relay can't replay old messages or bounce a device's own messages back, and
small messages are padded to 512-byte steps so their size says little. The relay still sees when devices are online,
roughly how much they send, and can drop messages. `npm run smoke` (see below) checks a pairing through a real relay
and that nothing readable crosses it.

The dev server has the same protocol built in (`../server/relay.ts`), used whenever `VITE_RELAY_URL` isn't set.
A phone can't reach the dev server at `localhost`, so the dev relay (only the relay, not the app) also listens on
this computer's network address one port below the server (5199 → 5198), and the pairing code carries that address.
The phone needs to be on the same Wi-Fi, and macOS may ask once whether Node may accept incoming connections.
