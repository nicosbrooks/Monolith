/// <reference lib="dom" />
import { expect, test, type Page } from '@playwright/test'
import { aesKey, b64u, checkCode, deriveKey, hmac, open, seal, syncRoom } from '../../src/link/crypto.ts'
import { library } from './shell.ts'

// Linking a phone, end to end: the browser shows a pairing code, and this test plays the phone (as
// apple/iOS/Link/Linker.swift does) through the relay the preview server runs. It checks what crosses the relay
// stays sealed, that records sync both ways, and that the browser's assistant can answer with the phone's model.

async function start(page: Page) {
  await page.goto(`http://link${Date.now().toString(36)}.localhost:5220/`)
  await page.fill('#su-name', 'Sam')
  await page.click('.su button[type=submit]')
  await page.click('.su-opt:has-text("This browser")')
  await page.click('.su button.primary[type=submit]')
  await expect(page.locator('.su')).toHaveCount(0)
}

/** The phone's end: a socket in the pairing room, and the sealed messages that come through it. */
async function phone(pairURL: string) {
  const q = new URL(pairURL).searchParams
  const room = q.get('r')!
  const secret = b64u.decode(q.get('s')!)
  expect(q.get('v')).toBe('2')
  const raw: string[] = []
  const inbox: Record<string, unknown>[] = []
  // Answer the code in its room: our key, and proof we read the secret.
  const kp = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits'])
  const pub = new Uint8Array(await crypto.subtle.exportKey('raw', kp.publicKey))
  const bytes = await deriveKey(kp.privateKey, b64u.decode(q.get('k')!), secret)
  const key = await aesKey(bytes)
  const code = new WebSocket(`ws://localhost:5220/relay?room=${room}`)
  await new Promise((r, j) => ((code.onopen = r), (code.onerror = j)))
  const inCode: string[] = []
  code.onmessage = (e) => (raw.push(String(e.data)), inCode.push(String(e.data)))
  code.send(JSON.stringify({ p: 'hello', k: b64u.encode(pub), m: b64u.encode(await hmac(secret, pub)), n: 'Test iPhone' }))
  // Then sync in the pairing's own room, which only the two key holders can work out.
  const sync = `ws://localhost:5220/relay?room=${await syncRoom(bytes)}`
  /** Frames the relay held in its cloud cache for this phone, with their ids, opened. */
  const held: { id: number; msg: Record<string, unknown> }[] = []
  // Opened (not on its own: as the phone does) before the handler runs, so held frames arrive in order.
  const join = async () => {
    const s = new WebSocket(sync)
    s.onmessage = async (e) => {
      const d = String(e.data)
      raw.push(d)
      const f = JSON.parse(d)
      if (typeof f.c !== 'string') return
      const m = await open<Record<string, unknown>>(key, f.c)
      inbox.push(m)
      if (typeof f.held === 'number') held.push({ id: f.held, msg: m })
    }
    await new Promise((r, j) => ((s.onopen = r), (s.onerror = j)))
    return s
  }
  const me = { ws: await join() }
  let q_ = Date.now() * 1000
  const send = async (msg: object) => {
    const frame = JSON.stringify({ c: await seal(key!, { ...msg, f: 'test-phone', q: ++q_ }) })
    me.ws.send(frame)
    return frame
  }
  const next = async (t: string, after = 0) => {
    await expect.poll(() => inbox.slice(after).some((m) => m.t === t), { timeout: 15_000 }).toBe(true)
    return inbox.slice(after).find((m) => m.t === t)!
  }
  return {
    get ws() {
      return me.ws
    },
    /** Goes offline: the browser's edits from now on go to the cloud cache. */
    leave: () => me.ws.close(),
    /** Back online: the relay hands over what it held first. */
    rejoin: async () => (me.ws = await join()),
    held, code, inCode, raw, inbox, send, next, check: await checkCode(bytes),
  }
}

test('a linked phone syncs sealed records and lends the browser its model', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  await start(page)
  await page.keyboard.press('ControlOrMeta+k')
  await page.keyboard.type('Add a device')
  // A command's name typed in ⌘K puts that command first.
  await expect(page.locator('[cmdk-item][aria-selected=true]')).toHaveText('Add a device')
  await page.keyboard.press('Enter')
  await page.getByRole('button', { name: 'Copy link' }).click()
  const url = await page.evaluate(() => navigator.clipboard.readText())
  expect(url).toMatch(/^monolith:\/\/pair\?/)

  const p = await phone(url)
  // The browser checks the proof, then says hello and sends what it has in the private room, all sealed.
  await expect(page.getByText('Test iPhone').first()).toBeVisible()
  // Both screens show the same six digits.
  await expect(page.locator('.link-check')).toContainText(p.check)
  // Nothing is said in the code's room after the handshake: anyone who saw the code learns nothing more.
  await page.waitForTimeout(300)
  expect(p.inCode.filter((d) => d.includes('"c"'))).toEqual([])
  p.code.close()
  const hi = await p.next('hi')
  expect(hi.c).toContain('files')
  await p.next('snap')
  await p.send({ t: 'hi', n: 'Test iPhone', c: ['files', 'model'], m: 'Test Model' })
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog', { name: 'Your phone' })).toHaveCount(0)

  // A note made on the phone shows up here.
  const first = await p.send({ t: 'put', recs: [{ id: 'phone-note-1', kind: 'note', title: 'Written on the phone', body: 'Hello from the phone', updatedAt: Date.now() }] })
  await library(page) // Recent docs and notes are in the sidebar
  await expect(page.getByText('Written on the phone').first()).toBeVisible()
  // The relay replaying an old frame can't undo a later edit.
  await p.send({ t: 'put', recs: [{ id: 'phone-note-1', kind: 'note', title: 'Renamed on the phone', body: 'Hello from the phone', updatedAt: Date.now() + 5 }] })
  await expect(page.getByText('Renamed on the phone').first()).toBeVisible()
  p.ws.send(first)
  await page.waitForTimeout(500)
  await expect(page.getByText('Written on the phone')).toHaveCount(0)

  // A picture in a phone doc arrives by hash: the browser asks for it, the phone sends it in pieces, and it shows.
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDK+mmyAAAAABJRU5ErkJggg==', 'base64')
  const h = Buffer.from(await crypto.subtle.digest('SHA-256', png)).subarray(0, 16).toString('hex')
  let mark = p.inbox.length
  await p.send({ t: 'put', recs: [{ id: 'phone-doc-1', kind: 'doc', title: 'Photo from the phone', body: `A picture:\n\n![board](monolith-file:${h})`, updatedAt: Date.now() }] })
  const want = await p.next('want', mark)
  expect(want.hs).toContain(h)
  await p.send({ t: 'file', h, nm: 'board.png', ty: 'image/png', sz: png.length, i: 0, of: 1, d: b64u.encode(new Uint8Array(png)) })
  await (await library(page)).locator('.rl-doc', { hasText: 'Photo from the phone' }).click()
  await expect.poll(() => page.locator('.ProseMirror img').evaluate((i: HTMLImageElement) => i.complete && i.naturalWidth), { timeout: 10_000 }).toBe(2)

  // A question goes to the phone's model, sealed, and its answer streams back.
  const before = p.inbox.length
  const bar = page.locator('.ask-field input:not([type=file])')
  await bar.fill('explain photosynthesis in one line')
  await bar.press('Enter')
  const ask = await p.next('ask', before)
  const msgs = ask.msgs as { role: string; content: string }[]
  expect(msgs.at(-1)!.content).toContain('photosynthesis')
  await p.send({ t: 'tok', id: ask.id, full: 'Plants turn light' })
  await p.send({ t: 'done', id: ask.id, full: 'Plants turn light into sugar.' })
  await expect(page.locator('.convo .cv-a .md')).toContainText('Plants turn light into sugar.')
  await expect(page.locator('.convo-model')).toContainText('Test Model on Test iPhone')

  // Nothing readable crossed the relay: every frame was the pairing hello, presence, or a sealed box.
  const plain = p.raw.filter((d) => /photosynthesis|on the phone|Sugar|sugar/.test(d))
  expect(plain).toEqual([])
  p.ws.close()
})

test('signing in is linking the phone, and edits made while it is away wait for it in the cloud cache', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  // Tests skip signing in unless they ask for it.
  await context.addInitScript(() => localStorage.setItem('monolith-signin', '1'))
  await page.goto(`http://signin${Date.now().toString(36)}.localhost:5220/`)

  // Nothing but the sign-in: the QR code, and no way past it without a phone.
  await expect(page.getByRole('heading', { name: 'Sign in with your phone' })).toBeVisible()
  await expect(page.locator('.si-qr svg')).toBeVisible()
  await page.keyboard.press('Control+,')
  await expect(page.locator('.modal')).toHaveCount(0)
  await page.getByRole('button', { name: 'Copy link' }).click()
  const url = await page.evaluate(() => navigator.clipboard.readText())
  expect(url).toMatch(/^monolith:\/\/pair\?/)

  const p = await phone(url)
  await expect(page.getByRole('heading', { name: 'Signed in with Test iPhone' })).toBeVisible()
  await expect(page.locator('.si-code')).toHaveText(p.check)
  p.code.close()
  await p.next('snap')
  await page.getByRole('button', { name: 'Continue' }).click()
  // Then the usual first-time setup.
  await page.fill('#su-name', 'Sam')
  await page.click('.su button[type=submit]')
  await page.click('.su-opt:has-text("This browser")')
  await page.click('.su button.primary[type=submit]')
  await expect(page.locator('.su')).toHaveCount(0)

  // The phone goes offline. A doc written now goes to the cloud cache, sealed.
  p.leave()
  await page.keyboard.press('Control+n')
  await expect(page.locator('.doc-title')).toBeFocused()
  await page.keyboard.type('Written while the phone was away')
  await page.keyboard.press('Enter')
  await page.keyboard.type('Kept for it in the cloud.')
  await page.locator('.doc-title').focus() // ⌘K is the editor's link shortcut
  await page.keyboard.press('ControlOrMeta+k')
  await page.locator('.qa input').fill('Add a device')
  await expect(page.locator('[cmdk-item][aria-selected=true]')).toHaveText('Add a device')
  await page.keyboard.press('Enter')
  await expect(page.locator('.cache-line')).toContainText(/Cloud cache \S+%/)
  await expect(page.locator('.cache-line')).toContainText(/edits? waits? for your phone/)
  await expect(page.locator('.cache-line')).toContainText('of 20 MB')
  await expect(page.locator('.cache-line .usage-ring')).toBeVisible()
  // The rail shows the ring too, only while something waits.
  await expect(page.locator('.rl-cache .usage-ring')).toBeVisible()

  // Emptying the cache keeps the edit here instead, and nothing more goes to the cloud while it's off.
  await page.locator('.cache-line').getByRole('button', { name: 'Empty' }).click()
  await page.getByRole('button', { name: 'Empty and turn off' }).click()
  await expect(page.locator('.cache-line')).toContainText(/edits? waits? in this browser/)
  await expect(page.locator('.rl-cache')).toHaveCount(0)
  await page.locator('.cache-line').getByRole('button', { name: 'Use cloud cache' }).click()
  await expect(page.locator('.cache-line')).toContainText(/edits? waits? for your phone/)

  // Back online: the held edit comes first, and once the phone says it has it the cache is empty.
  const mark = p.held.length
  await p.rejoin()
  await expect.poll(() => p.held.slice(mark).some((h) => JSON.stringify(h.msg).includes('Written while the phone was away')), { timeout: 15_000 }).toBe(true)
  const doc = p.held.slice(mark).find((h) => JSON.stringify(h.msg).includes('Written while the phone was away'))!
  expect((doc.msg.recs as { body: string }[])[0].body).toContain('Kept for it in the cloud.')
  p.ws.send(JSON.stringify({ took: Math.max(...p.held.map((h) => h.id)) }))
  await expect(page.locator('.cache-line')).toHaveCount(0)
  await expect(page.locator('.link-row').first()).toContainText('Connected')

  // Nothing readable ever reached the relay.
  expect(p.raw.filter((d) => /phone was away|Kept for it/.test(d))).toEqual([])

  // Unlinking the only phone signs out: the sign-in comes back, and the work stays.
  await page.getByRole('button', { name: 'Unlink' }).click()
  await page.getByRole('button', { name: 'Unlink and sign out' }).click()
  await expect(page.getByRole('heading', { name: 'Sign in with your phone' })).toBeVisible()
  p.ws.close()
})
