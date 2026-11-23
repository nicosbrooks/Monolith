import { useEffect, useRef, useState } from 'react'
import QRCode from 'qrcode'
import { Check, Copy, Smartphone } from 'lucide-react'
import { APP_NAME } from '../brand'
import { beginPairing, cancelPairing, localRelay, useLink } from '../link/link'
import { useInertBehind } from './Setup'
import { toast } from './Toast'

/**
 * Signing in is linking your phone: the first thing a browser with no linked phone shows. There's no account and no
 * password. The QR code carries a one-time key exchange, and from then on only the phone and this browser hold the key.
 * Edits made here while the phone is offline wait in the relay's cloud cache, sealed, until it collects them.
 */
export function SignIn({ onDone }: { onDone: () => void }) {
  const session = useLink((s) => s.session)
  const [svg, setSvg] = useState('')
  const root = useRef<HTMLDivElement>(null)
  useInertBehind(root)
  // On a phone's own browser there's nothing to scan with: the pairing link opens the app instead.
  const onPhone = /iPhone|iPad|Android/.test(navigator.userAgent)

  useEffect(() => {
    if (!useLink.getState().session) void beginPairing()
  }, [])
  useEffect(() => {
    if (!session?.url) return setSvg('')
    void QRCode.toString(session.url, { type: 'svg', margin: 0, errorCorrectionLevel: 'M', color: { dark: '#000000', light: '#ffffff' } }).then(setSvg)
  }, [session?.url])

  const linked = session?.state === 'linked'
  const done = () => (cancelPairing(), onDone())

  return (
    <div className="su si" role="dialog" aria-modal="true" aria-labelledby="si-title" ref={root}>
      <div className="su-card si-card">
        <img className="su-logo" src="/favicon.svg" alt="" />
        {linked ? (
          <div className="si-linked">
            <span className="si-tick" aria-hidden="true"><Check size={20} /></span>
            <h1 id="si-title">Signed in with {session.phone}</h1>
            {session.check && (
              <p>
                Your phone shows <b className="si-code">{session.check}</b> too. If it doesn’t, something sat in between: unlink it from Your devices.
              </p>
            )}
            <button className="btn primary" autoFocus onClick={done}>Continue</button>
          </div>
        ) : (
          <>
            <h1 id="si-title">Sign in with your phone</h1>
            <p>
              {onPhone ? `Open ${APP_NAME} on this phone to link it.` : `Scan this code with ${APP_NAME} on your iPhone.`} Your work lives on your phone. Edits you make here wait, sealed, until it’s back online.
            </p>
            {onPhone ? (
              session?.url && <a className="btn primary si-open" href={session.url}><Smartphone size={16} aria-hidden="true" /> Open in {APP_NAME}</a>
            ) : (
              <div className="si-qr" aria-label="Sign-in code" role="img" dangerouslySetInnerHTML={{ __html: svg }} />
            )}
            {session?.state === 'error' ? (
              <p className="su-error" role="alert">
                {session.error} <button className="text-btn" onClick={() => void beginPairing()}>Show a new code</button>
              </p>
            ) : (
              <p className="si-wait"><span className="pulse-dot" aria-hidden="true" /> Waiting for your phone…</p>
            )}
            {!onPhone && (
              <ol className="si-steps">
                <li>Open the Camera, or {APP_NAME} → Settings → <b>Link a computer</b>.</li>
                <li>Point it at the code, then check both screens show the same six digits.</li>
              </ol>
            )}
            {localRelay && (
              <p className="su-hint">
                {session?.lan
                  ? 'Dev mode: your phone needs to be on the same Wi-Fi as this computer.'
                  : 'Dev mode: no network a phone can reach, so only a simulator can join. Set VITE_RELAY_URL to the hosted relay to sign in from anywhere.'}
              </p>
            )}
            {session?.url && (
              <button className="btn su-link si-copy" onClick={() => (void navigator.clipboard.writeText(session.url), toast('Sign-in link copied'))}>
                <Copy size={15} aria-hidden="true" /> Copy link
              </button>
            )}
          </>
        )}
      </div>
    </div>
  )
}

/** Tests drive the app without a phone, unless a test sets this to check signing in itself. */
export function signInSkipped() {
  try {
    return navigator.webdriver && !localStorage.getItem('monolith-signin')
  } catch {
    return navigator.webdriver
  }
}
