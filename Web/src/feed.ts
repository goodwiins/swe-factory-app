import { useEffect, useState } from 'react'

export type Host = {
  id: string, name: string, state: 'connecting' | 'online' | 'offline',
  seen?: number, chip?: string, memory?: string, free?: number, source?: string,
  herdrError: boolean, recordError: boolean
}
export type Agent = {
  mac: string, name: string, runtime: string, status: string,
  activity?: string, job?: string
}
export const lanes = ['Needs you', 'Working now', 'Waiting', 'Unconfirmed'] as const
export type Lane = typeof lanes[number]
export type Job = {
  mac: string, id: string, title: string, issue: string, repo: string, phase: string,
  lane: Lane, activity: string, ci: string, reasons: string[], checks: string[], workers: string[],
  waits: string[], pr?: number, round?: string, prURL?: string, issueURL?: string, live: boolean
  decisionGuide?: string, questionURL?: string
}
export type Snapshot = { demo: boolean, hosts: Host[], agents: Agent[], jobs: Job[] }

export function useFeed() {
  const [snapshot, setSnapshot] = useState<Snapshot>()
  const [state, setState] = useState<'connecting' | 'connected' | 'offline' | 'locked'>('connecting')
  const [version, setVersion] = useState(0)
  function reconnect() { setVersion(v => v + 1) }

  useEffect(() => {
    let stream: EventSource | undefined
    let timer: number
    let retrying = false
    const abort = new AbortController()

    function retry() {
      if (retrying) return
      retrying = true
      abort.abort()
      stream?.close()
      clearTimeout(timer)
      setState('offline')
      timer = window.setTimeout(reconnect, 4000)
    }
    async function open() {
      const result = await fetch('/api/session', { signal: abort.signal })
      if (!result.ok) throw Error()
      const { allowed } = await result.json()
      if (abort.signal.aborted) return
      if (!allowed) {
        clearTimeout(timer)
        setSnapshot(undefined)
        setState('locked')
        return
      }
      stream = new EventSource('/api/events')
      stream.onmessage = event => {
        const data: Snapshot = JSON.parse(event.data)
        clearTimeout(timer)
        setSnapshot(data)
        setState('connected')
        timer = window.setTimeout(retry, 16000)
      }
      stream.onerror = retry
    }
    function resume() {
      if (document.visibilityState === 'visible') {
        setState('connecting')
        reconnect()
      }
    }
    timer = window.setTimeout(retry, 16000)
    open().catch(() => { if (!abort.signal.aborted) retry() })
    document.addEventListener('visibilitychange', resume)
    window.addEventListener('online', resume)
    window.addEventListener('offline', retry)
    return () => {
      document.removeEventListener('visibilitychange', resume)
      window.removeEventListener('online', resume)
      window.removeEventListener('offline', retry)
      abort.abort()
      stream?.close()
      clearTimeout(timer)
    }
  }, [version])
  return { snapshot, state, reconnect }
}
