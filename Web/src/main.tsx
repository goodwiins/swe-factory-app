import { useEffect, useRef, useState, type FormEvent } from 'react'
import { createRoot } from 'react-dom/client'
import {
  Activity, AlertCircle, ArrowUpRight, Bell, CheckCircle2, ChevronDown, ChevronRight,
  CircleDashed, CircleX, Clock3, Columns3, GitPullRequest, Inbox, Laptop, List,
  LockKeyhole, Monitor, MonitorSmartphone, Radio, RefreshCw, Search, Terminal, X,
} from 'lucide-react'
import { lanes, useFeed, type Agent, type Host, type Job, type Lane, type Snapshot } from './feed'
import './style.css'

const tabs = [
  ['Active jobs', 'Jobs', Inbox], ['Needs you', 'Needs you', Bell],
  ['Pull requests', 'PRs', GitPullRequest], ['Agents', 'Agents', Terminal], ['Macs', 'Macs', MonitorSmartphone],
] as const
type Page = typeof tabs[number][0]
const styles = {
  'Needs you': ['amber', AlertCircle], 'Working now': ['blue', Activity],
  Waiting: ['violet', Clock3], Unconfirmed: ['slate', CircleDashed],
} as const
const machineIcon = (host: Host) => /book/i.test(host.name) ? Laptop : Monitor
const key = (job: Job) => job.mac + '/' + job.id
const lastSeen = (host: Host) => host.seen ? new Date(host.seen * 1000).toLocaleString() : 'No reading yet'
const hostState = (host: Host) => host.state === 'online' && host.herdrError ? 'Herdr unavailable' : host.state

function Unlock({ connected }: { connected: () => void }) {
  const [warning, setWarning] = useState('')
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const secret = new FormData(event.currentTarget).get('key')
    try {
      const result = await fetch('/api/session', {
        method: 'POST', headers: { 'Content-Type': 'text/plain' }, body: String(secret).trim(),
      })
      if (result.ok) connected()
      else setWarning('Check the current key on the host Mac.')
    } catch { setWarning('Check your connection to the host Mac.') }
  }
  return <form onSubmit={submit} className="unlock">
    <img src="/180.png" alt="" width="72" />
    <h1>SWE Factory</h1>
    <p>Enter the access key shown in the host Mac’s terminal.</p>
    <input type="password" name="key" aria-label="Access key" autoComplete="off" required placeholder="Access key" />
    {warning && <p role="alert">{warning}</p>}
    <button className="primary">Connect</button>
  </form>
}

function LaneLabel({ lane }: { lane: Lane }) {
  const [color, Icon] = styles[lane]
  return <span className={'lane-label ' + color}><Icon size={16} />{lane}</span>
}

function Check({ ci }: { ci: string }) {
  if (!ci) return null
  const Icon = ci === 'pass' ? CheckCircle2 : ci === 'fail' ? CircleX : Clock3
  return <span className={'inline-flex items-center gap-1 ' + (ci === 'pass' ? 'green' : ci === 'fail' ? 'red' : 'slate')}>
    <Icon size={14} />CI {ci === 'pass' ? 'passed' : ci === 'fail' ? 'failed' : ci}
  </span>
}

function Ticket({ job, host, workers, select }: { job: Job, host: Host, workers: string[], select: () => void }) {
  const Device = machineIcon(host)
  const stale = host.state !== 'online'
  return <button className="ticket" onClick={select}>
    <span className="flex items-center gap-2 text-xs font-medium">
      <span className="ticket-id">{job.issue || job.id}</span>
      <span className="truncate">{job.repo}</span>
      {job.pr && <span className="pr"><GitPullRequest size={13} />#{job.pr}</span>}
    </span>
    <strong>{job.title}</strong>
    <span className="tags">
      <span className="phase">{job.phase}</span>
      {job.round && <span>{job.round}</span>}
      <Check ci={job.ci} />
      {job.reasons.length > 0 && job.reasons[0] !== 'CI failed' &&
        <span className={job.lane === 'Needs you' ? 'amber' : 'slate'}>{job.reasons[0]}</span>}
      {job.live && !job.reasons.length && job.activity !== job.phase &&
        (job.lane === 'Unconfirmed' || job.lane === 'Waiting') && <span>{job.activity}</span>}
      {!job.live && <span className="slate">Cached</span>}
    </span>
    <span className="ticket-footer">
      <Device size={15} /><span className="truncate">{host.name}</span>
      {stale && <span className="amber">Offline</span>}
      {workers.length > 0 && <span className="blue">Working on {workers.join(', ')}</span>}
      <ChevronRight size={15} className="ml-auto" />
    </span>
  </button>
}

function Worker({ agent, offline }: { agent: Agent, offline: boolean }) {
  const tone = offline ? 'slate' : agent.status === 'working' ? 'blue' : agent.status === 'blocked' ? 'amber' : 'slate'
  return <div className="worker">
    <Terminal size={17} />
    <div className="min-w-0 flex-1"><strong>{agent.name}</strong>
      <p>{[agent.runtime, agent.job, agent.activity].filter(Boolean).join(' · ')}</p>
    </div>
    <span className={'status ' + tone}>{offline ? 'Last seen ' : ''}{agent.status}</span>
  </div>
}

function Machine({ host, agents, memory }: { host: Host, agents: Agent[], memory: boolean }) {
  const Device = machineIcon(host)
  const stale = host.state !== 'online'
  return <section className="machine">
    <div className="flex items-center gap-2"><Device size={19} /><h2>{host.name}</h2>
      <span className={'status ml-auto ' + (stale || host.herdrError ? 'amber' : 'green')}>{hostState(host)}</span>
    </div>
    {stale && <p>Last reading · {lastSeen(host)}</p>}
    {host.recordError && <p className="amber">Factory records unavailable</p>}
    {memory && host.seen && <div className="hardware">
      <span>{host.chip} · {host.memory}</span>
      {host.free != null && <><meter max="100" value={host.free} aria-label="Estimated free memory" />
        <p>{host.free}% free memory</p></>}
      <p>{stale ? 'Last source · ' : ''}{host.source}</p>
    </div>}
    {agents.map((agent, i) => <Worker key={i} agent={agent} offline={stale} />)}
    {!agents.length && !stale && !host.herdrError && <p>No matching agents</p>}
  </section>
}

function Details({ job, host, agents, workers, close }: {
  job: Job, host: Host, agents: Agent[], workers: string[], close: () => void
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  useEffect(() => { dialog.current?.showModal() }, [])
  const question = job.live && host.state === 'online' && job.lane === 'Needs you' && job.questionURL &&
    /^https:\/\/linear\.app\/[A-Za-z0-9_-]+\/issue\/[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}#comment-fac70a11-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(job.questionURL) &&
    job.questionURL.startsWith(job.issueURL + '#comment-') && job.issueURL?.endsWith('/issue/' + job.issue) ? job.questionURL : undefined
  const links = [
    [job.questionURL ? undefined : job.issueURL, 'Linear', 'https://linear.app/'],
    [job.prURL, 'PR #' + job.pr, 'https://github.com/'],
  ]
  return <dialog ref={dialog} onClose={close} aria-labelledby="title">
    <div className="flex items-center justify-between"><LaneLabel lane={job.lane} />
      <button aria-label="Close details" className="icon" onClick={() => dialog.current?.close()}><X size={20} /></button>
    </div>
    <h2 id="title">{job.title}</h2>
    <p>{[job.issue || job.id, job.repo, host.name].filter(Boolean).join(' · ')}</p>
    {!job.live && <p className="amber">Cached job · Mac last reached {lastSeen(host)}</p>}
    {job.live && !agents.length && !workers.length && !job.reasons.length && <p>{job.activity}</p>}
    {workers.length > 0 && <p className="blue">Working on {workers.join(', ')}</p>}
    <div className="tags"><span className="phase">{job.phase}</span>{job.round}<Check ci={job.ci} /></div>
    {job.live && job.decisionGuide && <div className="decision">
      <h3>{job.reasons[0]}</h3>
      <p>{job.decisionGuide}</p>
      {question && <>
        <a href={question} target="_blank" rel="noreferrer">Open Factory question in Linear <ArrowUpRight size={15} /></a>
        <details><summary>Answer in Claude Code</summary>
          <p>Run <code>/swe-factory answers</code> on the job’s Mac in Claude Desktop’s Code tab or the interactive CLI. Answer in one place only.</p>
          <p>Extra grants and waivers require your own terminal.</p>
        </details>
      </>}
    </div>}
    {[...job.reasons.slice(job.decisionGuide ? 1 : 0), ...job.waits.map(id => 'Waiting on ' + id)].map((r, i) =>
      <p key={i} className="amber">{r}</p>)}
    {agents.map((agent, i) => <Worker key={i} agent={agent} offline={host.state !== 'online'} />)}
    {job.checks.length > 0 && <h3>Checks</h3>}
    {job.checks.map((check, i) => <p key={i}>{check}</p>)}
    <div className="flex gap-3">
      {links.map(([url, label, prefix]) => url && prefix && url.startsWith(prefix) &&
        <a key={label} href={url} target="_blank" rel="noreferrer">{label} <ArrowUpRight size={15} /></a>)}
    </div>
  </dialog>
}

function MonitorView({ data, live, refresh }: { data: Snapshot, live: boolean, refresh: () => void }) {
  const [page, setPage] = useState<Page>('Active jobs')
  const [mac, setMac] = useState('')
  const [query, setQuery] = useState('')
  const [board, setBoard] = useState(() => matchMedia('(min-width: 1050px)').matches)
  const [selected, setSelected] = useState('')
  const hosts = data.hosts.map(host => live ? host : { ...host, state: 'offline' as const })
  const hostOf = (id: string) => hosts.find(h => h.id === id)!
  const inScope = (id: string) => !mac || mac === id
  const match = (...fields: (string|undefined)[]) => fields.join(' ').toLowerCase().includes(query.trim().toLowerCase())
  const jobs = data.jobs.map(job => live && hostOf(job.mac).state === 'online' ? job : {
    ...job, lane: 'Unconfirmed' as const, live: false, workers: [],
    reasons: job.decisionGuide ? job.reasons.slice(1) : job.reasons, decisionGuide: undefined,
  })
  const workers = (job: Job) => job.workers.map(id => hostOf(id).name)
  const scoped = jobs.filter(j => inScope(j.mac) || (mac && j.workers.includes(mac)))
  const needs = scoped.filter(j => j.live && j.lane === 'Needs you')
  const prs = scoped.filter(j => j.pr)
  const list = (page === 'Needs you' ? needs : page === 'Pull requests' ? prs : scoped)
    .filter(j => match(j.title, j.issue, j.id, j.repo, j.phase, j.ci, j.pr?.toString(), ...j.reasons))
  const showMachines = page === 'Agents' || page === 'Macs'
  const agents = data.agents.filter(a =>
    inScope(a.mac) && match(a.name, a.job, a.runtime, a.status, a.activity, hostOf(a.mac).name))
  const machines = hosts.filter(h => inScope(h.id) && (agents.some(a => a.mac === h.id) ||
    (showMachines && match(h.name, h.chip))))
  const detail = jobs.find(j => key(j) === selected)
  useEffect(() => {
    if (selected && !detail) setSelected('')
  }, [selected, detail])
  const counts = [scoped.length, needs.length, prs.length,
    data.agents.filter(a => inScope(a.mac)).length, hosts.filter(h => inScope(h.id)).length]
  const useBoard = board && page === 'Active jobs'
  const streaming = live && hosts.some(h => h.state === 'online')
  const disconnected = hosts.filter(h => h.state === 'offline')
  function navigate(next: Page) {
    setPage(next)
    setQuery('')
    window.scrollTo(0, 0)
  }
  return <div className="shell">
    <aside>
      <div className="brand"><img width="39" height="39" src="/180.png" alt="" />SWE Factory</div>
      <nav aria-label="Main">
        {tabs.map(([name, short, Icon], i) => <button key={name} aria-label={name}
          aria-current={page === name ? 'page' : undefined} onClick={() => navigate(name)}>
          <Icon size={19} /><span className="wide">{name}</span><span className="compact">{short}</span>
          <span className={i === 1 && counts[i] ? 'count attention' : 'count'}>{counts[i]}</span>
        </button>)}
      </nav>
      <div className="hosts wide">
        <h3>Monitored Macs</h3>
        {hosts.map(h => <button key={h.id} onClick={() => { setMac(h.id); navigate('Macs') }}>
          <span className={'dot ' + (h.state === 'online' ? 'green' : 'slate')} />
          <span className="truncate">{h.name}</span>
          <span className="ml-auto text-xs">{h.state === 'online' ? h.memory : h.state}</span>
        </button>)}
      </div>
      <div className="wide foot"><LockKeyhole size={15} /> Read only</div>
    </aside>
    <main>
      <header>
        <h1>{page}</h1>
        {data.demo && <span className="demo">Sample data</span>}
        <div className={'connection ' + (streaming ? 'green' : 'amber')} aria-live="polite">
          <Radio size={16} />{streaming ? 'Live' : !live ? 'Reconnecting' : disconnected.length ? 'Offline' : 'Connecting'}
        </div>
        <button className="icon" onClick={refresh} aria-label="Reconnect" title="Reconnect"><RefreshCw size={16} /></button>
      </header>
      <div className="toolbar">
        <label className="search"><Search size={17} />
          <input type="search" value={query} onChange={e => setQuery(e.target.value)}
            placeholder={'Search ' + (showMachines ? page.toLowerCase() : 'jobs')} aria-label="Search" />
        </label>
        <label className="picker">
          <Monitor size={16} />
          <select aria-label="Filter by Mac" value={mac} onChange={e => setMac(e.target.value)}>
            <option value="">All Macs</option>
            {hosts.map(h => <option value={h.id} key={h.id}>{h.name}</option>)}
          </select><ChevronDown size={14} />
        </label>
        {page === 'Active jobs' && <div className="switch">
          <button aria-pressed={!board} aria-label="List" onClick={() => setBoard(false)}><List size={17} /></button>
          <button aria-pressed={board} aria-label="Board" onClick={() => setBoard(true)}><Columns3 size={17} /></button>
        </div>}
      </div>
      {(!live || disconnected.length > 0) && <p className="warning" role="status">
        {live ? disconnected.map(h => h.name).join(', ') + ' offline' : 'Connection lost'} · Showing last known readings
      </p>}
      {!showMachines && list.length > 0 && <div className={useBoard ? 'board' : 'list'}>
        {lanes.map(lane => {
          const rows = list.filter(j => j.lane === lane)
          if (!useBoard && !rows.length) return null
          return <section key={lane} className="lane">
            <h2><LaneLabel lane={lane} /><span>{rows.length}</span></h2>
            {rows.map(job => <Ticket key={key(job)} job={job} host={hostOf(job.mac)} workers={workers(job)} select={() => setSelected(key(job))} />)}
            {!rows.length && <div className="empty-col">No jobs</div>}
          </section>
        })}
      </div>}
      {showMachines && <div className="machines">
        {machines.map(host => <Machine key={host.id} host={host} memory={page === 'Macs'}
          agents={agents.filter(a => a.mac === host.id)} />)}
      </div>}
      {(showMachines ? !machines.length : !list.length) &&
        <div className="empty"><Inbox size={32} /><h2>
          {query ? 'No matches' : hosts.some(h => h.state === 'connecting') ? 'Checking Macs…' :
            page === 'Needs you' ? (live && !disconnected.length ? 'No decisions pending' : 'Waiting for live readings') : 'No ' + page.toLowerCase()}
        </h2>{(query || mac) && <button onClick={() => { setQuery(''); setMac('') }}>Clear filters</button>}</div>}
      {detail && <Details job={detail} host={hostOf(detail.mac)} workers={workers(detail)} close={() => setSelected('')}
        agents={data.agents.filter(a => a.job === detail.id && a.mac === detail.mac)} />}
    </main>
  </div>
}

function App() {
  const { snapshot, state, reconnect } = useFeed()
  if (state === 'locked') return <Unlock connected={reconnect} />
  if (!snapshot) return <div className="empty"><h1>SWE Factory</h1>
    <p>{state === 'offline' ? 'Check your connection to the host Mac.' : 'Connecting to your Macs…'}</p>
    <button onClick={reconnect}>Retry</button></div>
  return <MonitorView data={snapshot} live={state === 'connected'} refresh={reconnect} />
}

createRoot(document.getElementById('root')!).render(<App />)
if ('serviceWorker' in navigator) navigator.serviceWorker.register('/sw.js').catch(() => {})
