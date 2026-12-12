'use client'

// OAuth consent screen for Supabase Auth's OAuth 2.1 server.
// Supabase sends the browser here (Site URL + authorization path) with
// ?authorization_id=... when an app such as Claude asks to connect to an
// OnTrack account. The user signs in if needed, sees who is asking and
// what it can do, then allows or denies.

import { Suspense, useCallback, useEffect, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { createClient } from '@/lib/supabase/client'

type Details = {
  authorization_id: string
  redirect_uri: string
  client: { id: string; name: string; uri: string; logo_uri: string }
  user: { id: string; email: string }
  scope: string
}

type Stage =
  | { kind: 'loading' }
  | { kind: 'signin' }
  | { kind: 'consent'; details: Details }
  | { kind: 'leaving' }
  | { kind: 'error'; message: string }

const CAN_DO = [
  "See today's tasks, supplements, sessions and whether your check-in is done",
  'Create tasks and mark tasks or supplements done',
  'Book, start, stop and cancel your sessions, including sessions in your groups',
]
const CANNOT_DO = [
  'See your check-in answers or Apple Health data',
  'Message friends, or change sessions other people booked',
]

function ConsentInner() {
  const params = useSearchParams()
  const authorizationId = params.get('authorization_id')
  const [stage, setStage] = useState<Stage>({ kind: 'loading' })
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState<string | null>(null)
  const [formError, setFormError] = useState<string | null>(null)

  const load = useCallback(async () => {
    if (!authorizationId) {
      setStage({ kind: 'error', message: 'This link is missing its request id. Start the connection again from Claude.' })
      return
    }
    const supabase = createClient()

    // Coming back from an emailed sign-in link (PKCE code or implicit tokens).
    const url = new URL(window.location.href)
    const code = url.searchParams.get('code')
    const hash = new URLSearchParams(window.location.hash.replace(/^#/, ''))
    if (code) {
      await supabase.auth.exchangeCodeForSession(code)
    } else if (hash.get('access_token') && hash.get('refresh_token')) {
      await supabase.auth.setSession({ access_token: hash.get('access_token')!, refresh_token: hash.get('refresh_token')! })
    }
    if (code || hash.get('access_token')) {
      window.history.replaceState(null, '', `${url.pathname}?authorization_id=${encodeURIComponent(authorizationId)}`)
    }

    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      setStage({ kind: 'signin' })
      return
    }

    const { data, error } = await supabase.auth.oauth.getAuthorizationDetails(authorizationId)
    if (error || !data) {
      setStage({ kind: 'error', message: error?.message ?? 'This request has expired. Start the connection again from Claude.' })
      return
    }
    if (!('authorization_id' in data)) {
      // Already allowed before: go straight back.
      setStage({ kind: 'leaving' })
      window.location.href = data.redirect_url
      return
    }
    setStage({ kind: 'consent', details: data as Details })
  }, [authorizationId])

  useEffect(() => { load() }, [load])

  async function signInWithPassword(e: React.FormEvent) {
    e.preventDefault()
    setFormError(null)
    setBusy(true)
    const { error } = await createClient().auth.signInWithPassword({ email, password })
    setBusy(false)
    if (error) { setFormError(error.message); return }
    setStage({ kind: 'loading' })
    load()
  }

  async function emailLink() {
    setFormError(null)
    if (!email) { setFormError('Enter your email first.'); return }
    setBusy(true)
    const back = `${window.location.origin}${window.location.pathname}?authorization_id=${encodeURIComponent(authorizationId ?? '')}`
    const { error } = await createClient().auth.signInWithOtp({
      email,
      options: { emailRedirectTo: back, shouldCreateUser: false },
    })
    setBusy(false)
    if (error) { setFormError(error.message); return }
    setNote('Check your email and open the sign-in link on this device. It brings you back here.')
  }

  async function decide(allow: boolean) {
    if (!authorizationId) return
    setBusy(true)
    const supabase = createClient()
    const { data, error } = allow
      ? await supabase.auth.oauth.approveAuthorization(authorizationId)
      : await supabase.auth.oauth.denyAuthorization(authorizationId)
    if (error || !data) {
      setBusy(false)
      setStage({ kind: 'error', message: error?.message ?? 'Something went wrong. Try again from Claude.' })
      return
    }
    setStage({ kind: 'leaving' })
    window.location.href = data.redirect_url
  }

  async function signOut() {
    await createClient().auth.signOut()
    setStage({ kind: 'signin' })
  }

  return (
    <div className="min-h-screen flex items-center justify-center px-6">
      <div className="card w-full max-w-sm">
        {stage.kind === 'loading' && <p className="text-sm text-text-dim">Loading…</p>}
        {stage.kind === 'leaving' && <p className="text-sm text-text-dim">Taking you back…</p>}

        {stage.kind === 'error' && (
          <>
            <h1 className="text-xl font-semibold mb-2">Can&apos;t connect</h1>
            <p role="alert" className="text-sm text-red-400">{stage.message}</p>
          </>
        )}

        {stage.kind === 'signin' && (
          <>
            <h1 className="text-xl font-semibold mb-1">Sign in to OnTrack</h1>
            <p className="text-sm text-text-dim mb-6">An app wants to connect to your OnTrack account. Sign in first.</p>
            <form onSubmit={signInWithPassword} className="space-y-3">
              <div>
                <label htmlFor="consent-email" className="block text-xs text-text-dim mb-1">Email</label>
                <input id="consent-email" type="email" className="input" placeholder="you@example.com"
                  value={email} onChange={e => setEmail(e.target.value)} required autoComplete="email" />
              </div>
              <div>
                <label htmlFor="consent-password" className="block text-xs text-text-dim mb-1">Password</label>
                <input id="consent-password" type="password" className="input" placeholder="Your password"
                  value={password} onChange={e => setPassword(e.target.value)} autoComplete="current-password" />
              </div>
              {formError && <p role="alert" className="text-sm text-red-400">{formError}</p>}
              {note && <p role="status" className="text-sm text-text-dim">{note}</p>}
              <button type="submit" className="btn-primary w-full" disabled={busy || !password}>
                {busy ? 'Signing in…' : 'Sign in'}
              </button>
            </form>
            <button type="button" onClick={emailLink} disabled={busy}
              className="w-full mt-3 text-sm text-text-dim underline underline-offset-4 disabled:opacity-50">
              No password? Email me a sign-in link
            </button>
          </>
        )}

        {stage.kind === 'consent' && (
          <>
            <h1 className="text-xl font-semibold mb-1">Allow {stage.details.client.name}?</h1>
            <p className="text-sm text-text-dim mb-5">
              It wants to use your OnTrack account ({stage.details.user.email}).
            </p>
            <p className="text-xs text-text-muted uppercase tracking-wide mb-2">It will be able to</p>
            <ul className="text-sm space-y-1.5 mb-4 list-disc pl-5">
              {CAN_DO.map(item => <li key={item}>{item}</li>)}
            </ul>
            <p className="text-xs text-text-muted uppercase tracking-wide mb-2">It won&apos;t be able to</p>
            <ul className="text-sm space-y-1.5 mb-6 list-disc pl-5 text-text-dim">
              {CANNOT_DO.map(item => <li key={item}>{item}</li>)}
            </ul>
            <div className="flex gap-3">
              <button type="button" onClick={() => decide(false)} disabled={busy}
                className="flex-1 rounded-lg border border-white/15 px-4 py-2 text-sm disabled:opacity-50">
                Deny
              </button>
              <button type="button" onClick={() => decide(true)} disabled={busy} className="btn-primary flex-1">
                Allow
              </button>
            </div>
            <p className="text-xs text-text-muted mt-5">
              Not you? <button type="button" onClick={signOut} className="underline underline-offset-4">Sign out</button>
            </p>
          </>
        )}
      </div>
    </div>
  )
}

export default function ConsentPage() {
  return (
    <Suspense fallback={null}>
      <ConsentInner />
    </Suspense>
  )
}
