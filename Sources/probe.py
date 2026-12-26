"""One Mac's snapshot, or one explicit Herdr action. Also runs over SSH stdin.

Keep this standalone for the system Python on the other Mac. No daemon, no
terminal reads, no Factory writes. The dashboard owns live jobs and PR checks.
"""
import datetime
import fcntl
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import sys
import time
import unicodedata
import uuid

ROOT = Path.home() / ".claude/factory"
HERDR = next((str(p) for p in (Path.home() / ".local/bin/herdr", Path("/opt/homebrew/bin/herdr"),
                                Path("/usr/local/bin/herdr")) if os.access(p, os.X_OK)), None)
JOB = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,120}")
PANE = re.compile(r"w[A-Za-z0-9]{1,20}:p[A-Za-z0-9]{1,20}")
TERMINAL = re.compile(r"term_[0-9a-f]{1,48}")
PROBE_VERSION = 1
REPO = re.compile(r"[a-z0-9][a-z0-9-]{0,39}")
CAP = 2 * 1024 * 1024
# Job sessions, plus the loops that Factory's watchdog starts and prompts.
RESERVED = re.compile(r"fjob-.*|factory(?:-[0-9]+)?|merge|review", re.IGNORECASE | re.DOTALL)
# The longest a job lease can outlive the last write to its record.
LEASE_MAX = 6 * 3600


def read_bytes(*parts, root=None):
    """Only bounded, regular, unlinked-to-elsewhere files below Factory."""
    try:
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        fd = os.open(root or ROOT, flags)
        try:
            device = os.fstat(fd).st_dev
            for part in parts[:-1]:
                new = os.open(part, flags, dir_fd=fd)
                os.close(fd)
                fd = new
            file = os.open(parts[-1], os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=fd)
        finally:
            os.close(fd)
        with os.fdopen(file, "rb") as stream:
            info = os.fstat(file)
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_dev != device:
                return None
            raw = stream.read(CAP + 1)
            return raw if len(raw) <= CAP else None
    except (OSError, ValueError):
        return None


def read_record(*parts):
    try:
        doc = json.loads(read_bytes(*parts) or b"null")
        return doc if isinstance(doc, dict) else None
    except (ValueError, RecursionError):
        return None


def listing(folder):
    """Names in a Factory folder. None means that it exists but cannot be read."""
    try:
        fd = os.open(ROOT / folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            return os.listdir(fd)
        finally:
            os.close(fd)
    except FileNotFoundError:
        return []
    except OSError:
        return None


def names(folder):
    return listing(folder) or []


def text(value, limit=150):
    return " ".join(value.split())[:limit] if isinstance(value, str) else ""


def number(value):
    return int(value) if re.fullmatch(r"[0-9]{1,9}", str(value)) else None


def metric(*args):
    try:
        return subprocess.check_output(args, text=True, timeout=2, stderr=subprocess.DEVNULL).strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def hostname():
    return metric("/usr/sbin/scutil", "--get", "LocalHostName") or socket.gethostname().split(".")[0]


def account_id():
    # Both routes must reach the same Mac and login. Keep raw hardware IDs out of snapshots.
    record = metric("/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice")
    match = re.search(r'"IOPlatformUUID"\s*=\s*"([0-9a-fA-F-]{36})"', record)
    if not match:
        return None
    return hashlib.sha256(("factory-mac-v1:" + match[1].lower() + ":" + str(os.getuid())).encode()).hexdigest()


def hardware():
    memory = metric("/usr/sbin/sysctl", "-n", "hw.memsize")
    free = re.search(r"percentage:\s*(\d+)%", metric("/usr/bin/memory_pressure", "-Q"))
    link = "This Mac"
    if os.getenv("SSH_CONNECTION"):
        peer = os.environ["SSH_CONNECTION"].split()[0]
        # route(8) reads a bare destination as IPv4 and rejects an IPv6 peer.
        route = metric("/sbin/route", "-n", "get", *(["-inet6"] if ":" in peer else []), peer)
        dev = re.search(r"interface: (\w+)", route)
        ports = metric("/usr/sbin/networksetup", "-listallhardwareports")
        label = "SSH"
        if dev:
            device = dev[1]
            port = re.search(r"Hardware Port: (.+)\nDevice: " + re.escape(device) + r"\n", ports)
            medium = port[1] if port else "SSH"
            label = ("Thunderbolt" if medium.startswith("Thunderbolt") else medium) + " · " + device
        link = label
    host = hostname()
    chip = metric("/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string")
    return dict(host=host, accountID=account_id(), chip=chip, ram=int(memory) if memory.isdigit() else 0,
                free=int(free[1]) if free else None, link=link)


def dashboard_owned(local, port):
    # Without root, lsof cannot see another user's sockets. Trust the dashboard
    # only when this user owns the server end of this very connection, so a
    # listener that takes the port later cannot answer. No answer from lsof
    # counts as untrusted, like no dashboard.
    out = metric("/usr/sbin/lsof", "-nP", "-iTCP@127.0.0.1:" + str(local), "-sTCP:ESTABLISHED", "-Fun")
    server = "n127.0.0.1:{}->127.0.0.1:{}".format(port, local)
    uid = None
    for line in out.splitlines():
        if line.startswith("p"):
            uid = None
        elif line.startswith("u"):
            uid = line[1:]
        elif line == server and uid == str(os.getuid()):
            return True
    return False


def dashboard_json(path, port):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=6)
    try:
        conn.connect()
        if not dashboard_owned(conn.sock.getsockname()[1], port):
            return None
        conn.request("GET", path)
        response = conn.getresponse()
        if response.status != 200 or not response.getheader("X-Factory-UI-Version"):
            return None
        raw = response.read(4 * CAP + 1)
        data = json.loads(raw) if len(raw) <= 4 * CAP else None
        return data if isinstance(data, dict) else None
    except (OSError, ValueError, RecursionError, http.client.HTTPException):
        pass
    finally:
        conn.close()
    return None


def dashboard(port=9417):
    data = dashboard_json("/api/jobs", port)
    if data and isinstance(data.get("rows"), list) and data.get("source") in ("live", "cache"):
        return data


def objects(value):
    return [v for v in value if isinstance(v, dict)] if isinstance(value, list) else []


def history(job, port=9417):
    if not JOB.fullmatch(job):
        raise RuntimeError("Invalid job ID.")
    data = dashboard_json("/api/jobs/" + job, port)
    if not data or data.get("id") != job or not isinstance(data.get("rounds"), list):
        raise RuntimeError("Review history unavailable. Check the dashboard on this Mac.")
    # Project the dashboard's verdicts only. Never return the raw job, session or artifact data.
    rounds = []
    for r in objects(data["rounds"])[-100:]:
        n = number(r.get("round"))
        if n is None:
            continue
        reviews = []
        for entry in objects(r.get("reviews"))[:40]:
            state, file = text(entry.get("state"), 64), text(entry.get("file"), 64)
            reviews.append(dict(lens=text(entry.get("lens"), 64), state=state, file=file,
                                mismatch=entry.get("mismatch") is True))
        verify = r.get("verify") if isinstance(r.get("verify"), dict) else {}
        rounds.append(dict(round=n, reviews=reviews, verdict=text(verify.get("verdict"), 64),
                           why=text(verify.get("why"), 320), shadow=verify.get("field") == "verify_shadow"))
    return dict(id=job, rounds=rounds[::-1])


def question_section(body):
    match = re.search(r"(?ms)^##[ \t]+For the human[ \t]*\n(.*?)(?=^##[ \t]|\Z)", body)
    return match[1].strip() if match else ""


def decision(job, kind, port=9417):
    if not JOB.fullmatch(job) or kind not in ("defect", "policy"):
        raise RuntimeError("This decision cannot be shown here.")
    data = dashboard_json("/api/jobs/" + job + "/artifact/decision", port) or {}
    body = data.get("text")
    if data.get("key") == "decision" and isinstance(body, str):
        lines = body.splitlines()
        if (len(lines) >= 3 and lines[0].strip().startswith("ESCALATE")
                and re.fullmatch(r"KIND:\s*" + kind.upper(), lines[1].strip())):
            section = question_section(body)
            if section:
                return dict(id=job, explanation=section)
    raise RuntimeError("No matching question on this Mac. Refresh the job.")


def check_rows(checks):
    rows = []
    for check in objects(checks.get("checks"))[:60]:
        url = text(check.get("url"), 340)
        rows.append(dict(name=text(check.get("name")), workflow=text(check.get("workflow")),
                         state=text(check.get("state"), 25),
                         url=url if re.fullmatch(r"https://github\.com/[A-Za-z0-9._/-]{1,300}", url) else None))
    return rows


def job_cache(job):
    doc = read_record("jobs", job, "job.json") or {}
    cache = doc.get("cache")
    if not isinstance(cache, dict):
        return {}
    if doc.get("id", job) != job or cache.get("id", job) != job:
        # Keep the per-Mac reading but withhold evidence for cross-Mac matching.
        return dict(cache, branch=None, id=None)
    return cache


def cached_rows():
    for job in names("jobs"):
        if JOB.fullmatch(job):
            cache = job_cache(job)
            if cache:
                yield dict(cache, id=job, title=cache.get("pr_title") or cache.get("request"))


def shared_identity(row, issue, cache):
    # Dashboard rows omit branch and creation time. Read only this Mac's
    # corresponding cache, and never put the branch into the snapshot.
    if not issue or row.get("group") == "live-only" or row.get("linear") != issue:
        return None, None
    branch, created = cache.get("branch"), cache.get("created")
    if (cache.get("linear") != issue or not isinstance(branch, str) or not branch.strip()
            or not isinstance(created, str) or "T" not in created
            or (cache.get("repo") and row.get("repo") and cache["repo"] != row["repo"])):
        return None, None
    try:
        datetime.datetime.fromisoformat(created.replace("Z", "+00:00"))
    except ValueError:
        return None, None
    fields = [row["id"], issue, branch, created]
    identity = hashlib.sha256(json.dumps(fields).encode()).hexdigest()
    updated = cache.get("updated_at")
    return identity, updated if type(updated) is int and 0 < updated < 2**63 else None


def factory_host():
    # The runtime's home name can differ from the Mac's network name.
    name = os.getenv("FACTORY_HOST")
    if not name:
        raw = read_bytes("nous-factory", "host", root=Path.home() / ".config")
        name = raw.decode(errors="replace").strip() if raw is not None else socket.gethostname().split(".")[0]
    return name.lower()


def epoch(value):
    try:
        if isinstance(value, str):
            return datetime.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except (OSError, ValueError, OverflowError):
        pass
    return None


OWNER_STATUSES = ("decision", "terminal", "captured", "processing", "checking", "held", "dependency")


def owner_status(row):
    """The engine's queue state. Dashboards before 0.2.173 omit the field."""
    value = row.get("owner_status")
    return value if value is None or value in OWNER_STATUSES else "checking"


def owner_decision(row, cache, linked, expected=None):
    """Project routing metadata only. A receipt is evidence of a posted question, never an answer."""
    job, phase = row["id"], row.get("phase")
    if (phase not in ("escalated", "pr-open") or row.get("live") is not True or not JOB.fullmatch(job)
            or row.get("group") == "live-only" or cache.get("id") != job
            # A live status settles the hold. The cache can keep one that ended.
            or row.get("hold") or ("owner_status" not in row and cache.get("hold"))
            or any(cache.get(k) != row.get(k) for k in ("phase", "linear", "round", "pr", "kind", "home"))
            or cache.get("home") not in (None, factory_host())
            or any(cache.get(k) is not None and not isinstance(cache[k], dict)
                   for k in ("decision", "answered", "resolve"))):
        return None
    shared = cache.get("decision") or {}
    kind = cache.get("kind") or shared.get("kind")
    if (shared.get("kind") not in (None, kind) or shared.get("round") not in (None, row.get("round"))
            or (phase == "pr-open" and not number(row.get("pr")))):
        return None
    asked = cache.get("escalated_at") or cache.get("asked_at")
    when = epoch(asked)
    if (not all(isinstance(cache.get(k), (str, type(None))) for k in ("pushed_head", "linear", "kind", "home"))
            or any(cache.get(k) is not None and type(cache[k]) is not int for k in ("pr", "round"))
            or (when is None and not (asked is None and phase == "escalated" and kind == "SENSITIVE"))):
        return None

    # Keep this scope in step with helper/chat.py. Re-asks, changed heads and
    # replacements must neither inherit an answer nor link to an old comment.
    scope = dict(asked=asked, linear=cache.get("linear"), pr=cache.get("pr"), phase=phase, kind=kind,
                 round=cache.get("round"), head=cache.get("pushed_head"))

    def result(state, *, deferred_at=None, **more):
        if "owner_status" in row:
            # Factory also sees captured choices and newer shared records.
            # It can quiet a cached question but never supply a missing one.
            status = owner_status(row)
            if status in ("captured", "processing", "checking") and state not in ("resolve", "terminal"):
                state, more = "recorded" if status == "processing" else status, {}
            elif state not in dict(decision=("reply", "followUp", "dialog"),
                                   terminal=("resolve", "terminal")).get(status, ()):
                return None
        stamp = json.dumps([job, scope, state, deferred_at], sort_keys=True).encode()
        return dict(state=state, key=hashlib.sha256(stamp).hexdigest(), kind=kind, **more)

    if phase == "escalated":
        if cache.get("resolve") and cache["resolve"].get("escalated_at") == cache.get("escalated_at"):
            return result("resolve")
        if kind == "SENSITIVE":
            return result("terminal")
    if kind not in ("POLICY", "DEFECT", None):
        return None
    raw = read_bytes("jobs", job, "decision.md")
    if not raw:
        return None
    try:
        body = raw.decode().replace("\r\n", "\n")
    except UnicodeError:
        return None
    lines = body.splitlines()
    if len(lines) < 2 or not lines[0].strip().startswith("ESCALATE"):
        return None
    header = re.fullmatch(r"KIND:\s*(POLICY|DEFECT|SENSITIVE)", lines[1].strip())
    if not header or kind not in (None, header[1]):
        return None
    kind = scope["kind"] = header[1]
    if kind == "SENSITIVE":
        return result("terminal") if phase == "escalated" else None
    if phase == "pr-open" and not text(shared.get("verdict") or lines[0]).startswith("ESCALATE"):
        return None
    question = question_section(body)
    if not question or (expected and expected != (kind.lower(), question)):
        return None
    scope["question"] = hashlib.sha256(question.encode()).hexdigest()[:12]
    # A local thread receipt can outlive the question Factory will accept.
    if cache.get("asked_q") != scope["question"]:
        return None
    answer = cache.get("answered") or {}
    current = answer.get("scope") == scope and (epoch(answer.get("at")) or 0) > when
    if current and answer.get("deferred") is not True:
        # "missing" is a delayed read of an earlier reply. Factory can
        # recover it on its own. Only an explicit deferral asks again.
        return result("checking" if answer.get("deferred") else "recorded")
    deferred_at = answer.get("at") if current else None
    if not cache.get("linear"):
        return result("dialog", deferred_at=deferred_at)
    if not linked:
        return None
    # helper/store.py comment_uuid uses the first 16 SHA-256 bytes with v4 bits.
    key = json.dumps([job, scope], sort_keys=True)
    digest = hashlib.sha256(("factory-comment:" + key).encode()).digest()
    thread = "fac70a11-" + str(uuid.UUID(bytes=digest[:16], version=4))[9:]
    if read_bytes("jobs", job, ".question-" + thread) != b"":
        return None
    return result("followUp" if current else "reply", thread=thread, deferred_at=deferred_at)


def dashboard_source(data):
    if not data:
        return "offline"
    command = data.get("command", {})
    status = command.get("status") if isinstance(command, dict) else "invalid"
    # The dashboard may serve its previous result while the live list refreshes.
    if status == "loading" or (data.get("source") == "live" and (
            status not in (None, "answer") or command.get("running") is True)):
        return "loading"
    return data.get("source", "offline")


def current_question(job, key, expected=None):
    if JOB.fullmatch(job) and re.fullmatch(r"[0-9a-f]{64}", key):
        data = dashboard() or {}
        rows = [r for r in objects(data.get("rows")) if r.get("id") == job]
        if len(rows) == 1 and dashboard_source(data) == "live":
            answer = job_row(rows[0], "live", expected).get("ownerDecision")
            if answer and answer["key"] == key:
                return answer
    raise RuntimeError("This question is no longer confirmed. Refresh the job.")


def job_row(row, source, expected=None):
    checks = row.get("checks") if source != "offline" else None
    ci = checks.get("state") if isinstance(checks, dict) else None
    issue = text(row.get("linear"))
    if not re.fullmatch(r"[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}", issue):
        issue = ""
    linear_url = text(row.get("linear_url"), 220)
    linked = issue and source != "offline" and re.fullmatch(
        r"https://linear\.app/[A-Za-z0-9_-]+/issue/" + issue, linear_url)
    pr = number(row.get("pr"))
    url = text(row.get("pr_url"), 220)
    valid = pr and source != "offline" and re.fullmatch(
        r"https://github\.com/[A-Za-z0-9-]+/[A-Za-z0-9_][A-Za-z0-9._-]*/pull/" + str(pr), url)
    cache = row if source == "offline" else job_cache(row["id"])
    identity, updated = shared_identity(row, issue, cache)
    routing = owner_decision(row, cache, linked, expected) if source == "live" else None
    shared = cache.get("decision") if isinstance(cache.get("decision"), dict) else {}
    kind = routing.pop("kind") if routing else row.get("kind") or shared.get("kind")
    checks = checks if isinstance(checks, dict) else {}
    waits = [dict(job=w["job"], kind=text(w.get("kind"), 64)) for w in objects(row.get("waits_on"))[:100]
             if isinstance(w.get("job"), str) and JOB.fullmatch(w["job"])]
    owner = row.get("lease") if isinstance(row.get("lease"), dict) else {}
    status = owner_status(row) if source == "live" and row.get("live") is True else None
    hold = text(row.get("hold"), 320) or ("On hold" if status == "held" else "")
    return dict(id=row["id"], title=text(row.get("title")), phase=text(row.get("phase")) or "unknown",
                identity=identity, updatedAt=updated, revision=number(cache.get("rev")) if identity else None,
                escalation=text(kind, 40) if row.get("phase") == "escalated" or routing else "",
                ownerDecision=routing, ownerStatus=status,
                maxRounds=number(row.get("max_rounds")), age=number(row.get("age_s")),
                cacheAge=number(row.get("cache_age_s")), heartbeat=number(row.get("lease_beat_age_s")),
                leaseHost=text(owner.get("host")), dependencies=waits,
                checks=check_rows(checks), moreChecks=number(checks.get("more")),
                repo=text(row.get("repo")), issue=issue, issueURL=linear_url if linked else None,
                pr=pr, prURL=url if valid else None, ci=text(ci), round=number(row.get("round")),
                hold=hold, home=text(row.get("home")),
                live=source == "live" and row.get("live") is True, lease=text(row.get("lease_state")))


def herdr_socket():
    # Resolve once per invocation the same way for inventory, input and attachment.
    if os.getenv("HERDR_SOCKET_PATH"):
        return os.environ["HERDR_SOCKET_PATH"]
    # HERDR_CONFIG_PATH changes the TOML file only, not the socket directory.
    config = os.getenv("XDG_CONFIG_HOME")
    folder = (Path(config) if config and os.path.isabs(config) else Path.home() / ".config") / "herdr"
    session = os.getenv("HERDR_SESSION")
    if session:
        if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*", session):
            raise RuntimeError("Invalid Herdr session.")
        folder = folder / "sessions" / session
    return str(folder / "herdr.sock")


def agent_input(action, pane, value, timeout):
    # Herdr's CLI takes text as a positional argument. Send the same API request
    # directly so task text and user-entered names never enter a process listing.
    field = "text" if action == "prompt" else "name"
    request = dict(id="factory-input", method="agent." + action, params={"target": pane, field: value})
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(timeout)
        conn.connect(herdr_socket())
        conn.sendall(json.dumps(request).encode() + b"\n")
        with conn.makefile("rb") as stream:
            raw = stream.readline(CAP + 1)
        doc = json.loads(raw) if len(raw) <= CAP and raw.endswith(b"\n") else None
    if isinstance(doc, dict) and doc.get("id") == request["id"] and not doc.get("error"):
        result = doc.get("result")
        if isinstance(result, dict) and isinstance(result.get("agent"), dict) and result["agent"].get("pane_id") == pane:
            return result
    raise RuntimeError("Herdr did not confirm the request.")


def herdr(*args, timeout=4):
    if not HERDR:
        raise RuntimeError("Herdr is not installed.")
    try:
        if args[:2] in (("agent", "prompt"), ("agent", "rename")):
            return agent_input(*args[1:], timeout=timeout)
        out = subprocess.run([HERDR, *args], timeout=timeout, stdin=subprocess.DEVNULL,
                             env=dict(os.environ, HERDR_SOCKET_PATH=herdr_socket()),
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True)
        doc = json.loads(out.stdout) if len(out.stdout) <= 4 * CAP else {}
        if isinstance(doc, dict) and isinstance(doc.get("result"), dict) and not doc.get("error"):
            return doc["result"]
    except (OSError, subprocess.SubprocessError, ValueError, RecursionError):
        pass
    raise RuntimeError("Herdr did not confirm the request.")


def sessions():
    doc = read_record("job-sessions.json")
    if doc is None:
        # Herdr can run without Factory. Only a confirmed absence permits controls.
        try:
            os.lstat(ROOT / "job-sessions.json")
        except FileNotFoundError:
            return {}, False
        except OSError:
            return {}, True
        return {}, True
    jobs = doc.get("jobs")
    if not isinstance(jobs, dict) or doc.get("version") != 1:
        return {}, True
    records = {key: (entry["agent"], entry.get("workspace_id")) for key, entry in jobs.items()
               if JOB.fullmatch(key) and isinstance(entry, dict) and isinstance(entry.get("agent"), str)
               and re.fullmatch(r"fjob-[a-z0-9-]{1,27}", entry["agent"])
               and isinstance(entry.get("workspace_id"), str)}
    return records, len(records) != len(jobs)


def lease_sessions():
    """Sessions that hold unfinished jobs here, and the live local ones by runtime.

    A job typed into any session has a lease but no job-sessions record.
    None means that the jobs folder or a recent job record could not be read.
    """
    jobs = listing("jobs")
    if jobs is None:
        return None
    held, live, now, here = set(), set(), time.time(), factory_host()
    for job in jobs:
        if not JOB.fullmatch(job):
            continue
        doc = read_record("jobs", job, "job.json")
        if doc is None:
            try:
                if now - os.lstat(ROOT / "jobs" / job / "job.json").st_mtime < LEASE_MAX:
                    return None
            except FileNotFoundError:
                pass
            except OSError:
                return None
            continue
        cache = doc.get("cache")
        lease = cache.get("lease") if isinstance(cache, dict) else None
        holder = lease.get("session") if isinstance(lease, dict) else None
        if (not isinstance(holder, str) or not holder or lease.get("handoff")
                or cache.get("phase") in ("closed", "merged", "abandoned")):
            continue
        held.add(holder.lower())
        beat, host = lease.get("beat"), lease.get("host")
        if type(beat) in (int, float) and now - beat < LEASE_MAX and (
                not isinstance(host, str) or host.lower() == here):
            live.add(holder.lower())
    return held, live


def session_keys(agent):
    """How Factory would name this agent's session in a lease."""
    session = agent.get("agent_session")
    value = session.get("value") if isinstance(session, dict) else None
    if not isinstance(value, str) or not value.strip():
        return set()
    return {value.strip().lower(), "codex-" + value.strip().lower()}


def activity_fields(agent, state):
    # Only the current integration label is for display. Keep free-form terminal
    # titles, historical labels, session references and token maps out of Swift.
    labels = agent.get("state_labels")
    label = labels.get(state) if isinstance(labels, dict) else None
    if isinstance(label, str):
        label = text("".join(c for c in label[:512]
                             if c.isspace() or not unicodedata.category(c).startswith("C")), 80)
    seq = agent.get("state_change_seq")
    return dict(activityLabel=label if isinstance(label, str) and label else None,
                interactiveReady=agent.get("interactive_ready") is True,
                changeSequence=seq if type(seq) is int and 0 < seq < 2**64 else None,
                launchPending=agent.get("launch_pending") is True)


def inventory(records, *, for_control=False, launch_name=None, fresh=None):
    """Agents in Herdr. `fresh` is a pane that this call just started, too new to hold a lease."""
    raw = herdr("agent", "list").get("agents")
    spaces = herdr("workspace", "list").get("workspaces")
    if not isinstance(raw, list) or not isinstance(spaces, list):
        raise RuntimeError("Unexpected Herdr version.")
    # A second workspace or agent can appear between the initial lookup and
    # this identity check. Even an empty workspace makes recovery ambiguous.
    if launch_name is not None and (
            sum(a.get("name") == launch_name for a in objects(raw)) != 1
            or sum(w.get("label") == launch_name for w in objects(spaces)) != 1):
        return []
    labels = {w["workspace_id"]: w.get("label") for w in spaces
              if isinstance(w, dict) and isinstance(w.get("workspace_id"), str)}
    leases = lease_sessions()
    unmatched = set()
    if leases is not None:
        unmatched = leases[1].difference(*(session_keys(a) for a in objects(raw)))
    agents = []
    seen = set()
    for a in raw:
        if not isinstance(a, dict):
            continue
        pane, wid = a.get("pane_id"), a.get("workspace_id")
        if not isinstance(pane, str) or not PANE.fullmatch(pane) or pane.split(":")[0] != wid:
            continue
        if pane in seen:
            raise RuntimeError("Herdr returned duplicate pane identifiers.")
        seen.add(pane)
        name, kind = text(a.get("name")), text(a.get("agent"))
        label = text(labels.get(wid))
        state = a.get("agent_status")
        if state not in ("idle", "working", "done", "blocked"):
            state = "unknown"
        owners = [job for job, pair in records.items() if pair == (name, wid)]
        job = None
        if (len(owners) == 1 and labels.get(wid) == name
                and sum(isinstance(x, dict) and x.get("name") == name for x in raw) == 1):
            job = owners[0]
        # Status changes are fine. A replaced agent, renamed workspace or
        # changed Factory association must invalidate a previously drawn button.
        session = a.get("agent_session")
        reference = [session.get(key) for key in ("source", "agent", "kind", "value")] if isinstance(session, dict) else None
        terminal = a.get("terminal_id")
        keys = session_keys(a)
        if pane == fresh:
            driving = False
        elif leases is None:
            driving = True
        elif keys:
            driving = not keys.isdisjoint(leases[0])
        else:
            # Without a session reference, any unmatched holder of this runtime could be this agent.
            driving = any(holder.startswith("anon-") or holder.startswith("codex-") == (kind == "codex")
                          for holder in unmatched)
        managed = (RESERVED.fullmatch(name) is not None or RESERVED.fullmatch(label) is not None or driving
                   or any(name == owner or wid == workspace for owner, workspace in records.values()))
        identity = [pane, wid, labels.get(wid), a.get("name"), kind, terminal, reference, job, managed]
        proof = hashlib.sha256(json.dumps(identity).encode()).hexdigest()
        agents.append(dict(id=pane, name=name, kind=kind or "Agent", status=state,
                           workspace=label or wid, job=job, proof=proof, focused=a.get("focused") is True,
                           managed=managed,
                           sessionVerified=(isinstance(session, dict) and isinstance(session.get("value"), str)
                                            and bool(session["value"].strip())),
                           controlReady=(not managed and wid in labels and isinstance(terminal, str)
                                         and TERMINAL.fullmatch(terminal) is not None
                                         and sum(isinstance(other, dict) and other.get("terminal_id") == terminal
                                                 for other in raw) == 1),
                           **activity_fields(a, state)))
        if for_control:
            agents[-1].update(terminal=terminal, identity=agent_identity(a), turn=agent_turn(a), leases=leases)
    return agents


def agent_identity(agent):
    return tuple(agent.get(key) for key in ("pane_id", "workspace_id", "terminal_id", "agent_session",
                                            "name", "agent"))


def agent_turn(agent):
    return (agent.get("agent_status"), agent.get("state_change_seq"),
            agent.get("launch_pending", False), agent.get("interactive_ready", False))


def projects():
    result = {}
    home = Path.home().resolve()
    for file in names("repos"):
        if not file.endswith(".json") or not REPO.fullmatch(file[:-5]):
            continue
        profile = read_record("repos", file) or {}
        path = profile.get("path")
        if (not isinstance(path, str) or not path.startswith(("/", "~/")) or "\x00" in path
                or ".." in Path(path).parts or profile.get("name") != file[:-5]):
            continue
        try:
            folder = Path(path).expanduser().resolve(strict=True)
            if folder.is_dir() and folder not in (home, Path("/")):
                result[file[:-5]] = str(folder)
        except (OSError, RuntimeError):
            continue
    # Older Factory installs have a built-in project and no repos directory.
    # Require the actual Factory installation and checkout, never fall back to $HOME.
    if not os.path.lexists(ROOT / "repos"):
        # Read only a literal legacy REPO declaration. Never execute the helper.
        source = read_bytes("bin", "factory") or b""
        paths = re.findall(rb'^REPO = HOME / "([a-zA-Z0-9_-]+)" / "([a-zA-Z0-9_-]+)"$', source, re.M)
        if len(paths) == 1:
            try:
                default = home.joinpath(*(part.decode("ascii") for part in paths[0])).resolve(strict=True)
                if default not in (home, Path("/")) and (default / ".git").exists():
                    result["nous"] = str(default)
            except (OSError, RuntimeError):
                pass
    return result


def checkout_id(folder):
    try:
        info = os.stat(folder)
    except OSError:
        return None
    return hashlib.sha256(json.dumps([folder, info.st_dev, info.st_ino]).encode()).hexdigest()


def snapshot():
    data = dashboard()
    source = dashboard_source(data)
    rows = data["rows"] if data else cached_rows()
    jobs = {r["id"]: job_row(r, source) for r in rows if isinstance(r, dict)
            and isinstance(r.get("id"), str) and JOB.fullmatch(r["id"])
            and r.get("group") not in ("no-cache", "unreadable")}
    records, record_error = sessions()
    error = None
    try:
        agents = inventory(records)
    except RuntimeError as exc:
        agents, error = [], str(exc)
    for job, (name, _) in records.items():
        row = jobs.setdefault(job, job_row({"id": job}, "offline"))
        row["record"] = name
        if not error and not any(a["job"] == job for a in agents):
            row["drift"] = True
    capabilities = [] if error or record_error else ["agentControls", "terminalV1"]
    checkouts = {name: key for name, path in projects().items() if (key := checkout_id(path))}
    return dict(hardware(), source=source, jobs=list(jobs.values()), agents=agents,
                probeVersion=PROBE_VERSION, capabilities=capabilities,
                projects=sorted(checkouts), checkouts=checkouts, herdrError=error, recordError=record_error)


def focus(host, pane, proof):
    agent = selected_agent(host, pane, proof, for_focus=True)
    reply = herdr("agent", "focus", pane).get("agent")
    if not isinstance(reply, dict) or agent_identity(reply) != agent["identity"]:
        raise RuntimeError("Focus unconfirmed. The agent may have changed. Check Herdr before retrying.")
    return {"message": "Focused " + pane + " in Herdr."}


def selected_agent(host, pane, proof, *, for_focus=False, fresh=None):
    if not host or host != hostname():
        raise RuntimeError("The target Mac changed. Refresh before trying again.")
    records, record_error = sessions()
    if record_error:
        raise RuntimeError("Factory ownership could not be checked on this Mac.")
    matches = [agent for agent in inventory(records, for_control=True, fresh=fresh)
               if agent["id"] == pane and agent["proof"] == proof]
    if len(matches) != 1:
        raise RuntimeError("Agent changed. Refresh and select it again.")
    agent = matches[0]
    if for_focus:
        if not isinstance(agent["terminal"], str) or not TERMINAL.fullmatch(agent["terminal"]):
            raise RuntimeError("Herdr did not identify a stable terminal.")
    else:
        if not agent["controlReady"]:
            raise RuntimeError("Only independent agents with a stable terminal can be controlled here.")
        if agent["launchPending"] or agent["status"] not in ("idle", "done", "working"):
            raise RuntimeError("Agent is blocked or not ready for input.")
    current = herdr("agent", "get", pane).get("agent")
    if (not isinstance(current, dict) or agent_identity(current) != agent["identity"]
            or (not for_focus and agent_turn(current) != agent["turn"])):
        raise RuntimeError("Agent or turn changed during verification. Select it again.")
    if sessions() != (records, False) or (not for_focus and lease_sessions() != agent["leases"]):
        raise RuntimeError("Factory ownership changed. Refresh before trying again.")
    return agent


def attach(host, pane, proof):
    agent = selected_agent(host, pane, proof)
    if not all(os.isatty(fd) for fd in (0, 1, 2)) or not HERDR:
        raise RuntimeError("Herdr attachment requires a live terminal.")
    try:
        os.write(1, b"\x1efactory-pty-v1:" + proof.encode("ascii") + b"\x1f")
        os.environ["HERDR_SOCKET_PATH"] = herdr_socket()
        os.execv(HERDR, [HERDR, "terminal", "attach", agent["terminal"]])
    except OSError:
        raise RuntimeError("Could not open the Herdr client.") from None


def prompt_text(value):
    if (not isinstance(value, str) or not value.strip() or len(value.encode("utf-8")) > 8192
            or any(ord(char) < 32 and char not in "\n\t" or ord(char) == 127 for char in value)):
        raise RuntimeError("Enter a task of 1–8192 UTF-8 bytes without terminal control characters.")
    if re.match(r"\s*owner\s*:", value, re.IGNORECASE):
        # Factory records this form as the owner's answer to a question.
        raise RuntimeError("Factory reads a task that starts with “owner:” as your answer. "
                           "Answer in Linear or your own terminal.")
    return value


class DeliveryUnknown(RuntimeError):
    """A request may already have reached Herdr."""


class RejectedLaunch(RuntimeError):
    """No matching launch and no create call, verified under the launch lock."""


def control(action, host, pane, proof, expected_state, sequence, value, *, launch=None):
    agent = selected_agent(host, pane, proof, fresh=pane if launch is not None else None)
    if launch is not None and (agent["identity"] != agent_identity(launch) or agent["turn"] != agent_turn(launch)):
        raise RuntimeError("Launched agent or turn changed.")
    state = agent["status"]
    if state != expected_state or sequence != str(agent["changeSequence"] or ""):
        raise RuntimeError("Agent state changed. Refresh before trying again.")
    if action == "prompt" and state in ("idle", "done"):
        if not agent["interactiveReady"]:
            raise RuntimeError("Herdr has not confirmed that this agent is ready for a task.")
        args, message = ("prompt", pane, prompt_text(value)), "Task sent to Herdr."
    elif action == "interrupt" and state == "working" and value == "":
        args, message = ("send-keys", pane, "esc"), "Escape sent. The agent was not stopped."
    elif (action == "rename" and isinstance(value, str) and re.fullmatch(r"[a-z][a-z0-9_-]{0,31}", value)
          and not RESERVED.fullmatch(value)):
        args, message = ("rename", pane, value), "Agent renamed in Herdr."
    else:
        raise RuntimeError("Action is unavailable for this agent, or the name is invalid.")
    try:
        herdr("agent", *args)
    except RuntimeError as exc:
        raise DeliveryUnknown("Delivery unconfirmed. Check Herdr before trying again.") from exc
    return {"message": message, "outcome": "delivered"}


def start(kind, project, nonce, *, host=None, initial="", recover=False, checkout=None):
    if host is not None and (not host or host != hostname()):
        raise RuntimeError("The target Mac changed. Refresh before trying again.")
    if initial != "":
        prompt_text(initial)
    if sessions()[1]:
        raise RuntimeError("Factory ownership could not be checked on this Mac.")
    if kind not in ("codex", "claude"):
        raise RuntimeError("Choose Codex or Claude Code.")
    if not REPO.fullmatch(project) or (not recover and checkout is None and project not in projects()):
        raise RuntimeError("This Factory project is unavailable on this Mac.")
    if recover and initial:
        raise RuntimeError("A launch check cannot send a task.")
    if not re.fullmatch(r"[a-f0-9]{12}", nonce):
        raise RuntimeError("Invalid launch ID.")
    # Local and SSH probes share the destination user's cache. Keep the empty
    # file in place so all contenders lock the same inode, even after a crash.
    locks = Path.home() / "Library/Caches/SWE Factory/launches"
    try:
        locks.mkdir(mode=0o700, parents=True, exist_ok=True)
        with (locks / nonce).open("ab") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return {"error": "Launch already in progress. Check Herdr before retrying."}
            return start_locked(kind, project, nonce, host, initial, recover, checkout)
    except OSError:
        raise RuntimeError("Could not coordinate this launch. Check Herdr before retrying.") from None


def launch_ready(agent, kind, *, inspect_blocked=False):
    pane, terminal = agent.get("pane_id"), agent.get("terminal_id")
    state = agent.get("agent_status")
    # Herdr 0.9.1 omits false flags from its JSON.
    return (agent.get("agent") == kind and agent.get("launch_pending", False) is False
            and isinstance(pane, str) and PANE.fullmatch(pane)
            and pane.split(":")[0] == agent.get("workspace_id")
            and isinstance(terminal, str) and TERMINAL.fullmatch(terminal)
            and (state == "working" or (inspect_blocked and state == "blocked")
                 or (state in ("idle", "done") and agent.get("interactive_ready") is True)))


def start_locked(kind, project, nonce, host, initial, recover, checkout):
    name = "desk-" + kind + "-" + nonce
    agents = herdr("agent", "list").get("agents")
    spaces = herdr("workspace", "list").get("workspaces")
    if not isinstance(agents, list) or not isinstance(spaces, list):
        raise RuntimeError("Could not check for a previous launch.")
    previous = [agent for agent in objects(agents) if agent.get("name") == name]
    workspaces = [space for space in objects(spaces) if space.get("label") == name]
    if previous or workspaces:
        if (len(previous) == len(workspaces) == 1 and launch_ready(previous[0], kind, inspect_blocked=recover)
                and previous[0]["workspace_id"] == workspaces[0].get("workspace_id")):
            records, error = sessions()
            matches = [a for a in inventory(records, for_control=True, launch_name=name)
                       if a["identity"] == agent_identity(previous[0]) and a["workspace"] == name
                       and a["controlReady"] and a["turn"] == agent_turn(previous[0])]
            if not error and len(matches) == 1:
                if matches[0]["status"] == "blocked":
                    return {"inspection": "blocked", "pane": matches[0]["id"], "proof": matches[0]["proof"]}
                return {"confirmedLaunch": nonce, "pane": matches[0]["id"], "proof": matches[0]["proof"],
                        "message": name + " already running. No duplicate started. No task sent on retry."}
        return {"error": "Unconfirmed launch " + name + " still exists. Check the agent and workspace "
                         "in Herdr before retrying. No workspace created or task sent."}
    if recover:
        return {"error": "No matching workspace found. Check Herdr before starting another agent."}
    cwd = projects().get(project)
    if not cwd:
        raise RejectedLaunch("This Factory project is unavailable on this Mac. Refresh and choose a project.")
    if checkout is not None and checkout_id(cwd) != checkout:
        raise RejectedLaunch("Factory checkout changed. Refresh and choose the project again.")
    try:
        created = herdr("workspace", "create", "--label", name, "--cwd", cwd, "--no-focus")
        root_pane = created.get("root_pane")
        pane = root_pane.get("pane_id") if isinstance(root_pane, dict) else None
        if not isinstance(pane, str) or not PANE.fullmatch(pane):
            raise RuntimeError()
        started = herdr("agent", "start", name, "--kind", kind, "--pane", pane, "--timeout", "30000", timeout=35)
        agent = started.get("agent")
        if (not isinstance(agent, dict) or agent.get("pane_id") != pane or agent.get("name") != name
                or not launch_ready(agent, kind)):
            raise RuntimeError()
    except RuntimeError:
        raise RuntimeError("Start unconfirmed. Check " + name + " in Herdr before retrying.") from None
    if initial:
        try:
            records, record_error = sessions()
            matches = [a for a in inventory(records, for_control=True, fresh=pane)
                       if a["identity"] == agent_identity(agent) and a["turn"] == agent_turn(agent)
                       and a["workspace"] == name]
            if record_error or len(matches) != 1:
                raise RuntimeError()
            selected = matches[0]
            control("prompt", host, pane, selected["proof"], selected["status"],
                    str(selected["changeSequence"] or ""), initial, launch=agent)
        except RuntimeError:
            return {"confirmedLaunch": nonce, "taskUnconfirmed": "true",
                    "message": "Started " + name + ". Initial task unconfirmed. Check Herdr before sending again."}
        return {"confirmedLaunch": nonce, "message": "Started " + name + " and sent its initial task."}
    return {"confirmedLaunch": nonce, "message": "Started " + name + " in Herdr."}


def input_action():
    try:
        args = json.loads(sys.stdin.buffer.read(65537))
        if not isinstance(args, list) or not args or not all(isinstance(arg, str) for arg in args):
            raise ValueError()
        for arg in args:
            arg.encode("utf-8")
    except (ValueError, RecursionError):
        raise RuntimeError("Invalid action payload.") from None
    if len(args) == 4 and args[0] == "focus":
        return focus(*args[1:])
    if (len(args) == 7 and args[0] == "start") or (len(args) == 5 and args[0] == "recover"):
        recover = args[0] == "recover"
        nonce = args[3]
        try:
            result = start(*args[1:4], host=args[4], recover=recover,
                           checkout=None if recover else args[5], initial="" if recover else args[6])
        except RejectedLaunch as error:
            return dict(outcome="rejected", launchID=nonce, error=str(error))
        except RuntimeError as error:
            return dict(outcome="uncertain", launchID=nonce, error=str(error))
        if recover and result.get("inspection") == "blocked":
            outcome = "blocked"
        elif result.get("confirmedLaunch") != nonce:
            outcome = "uncertain"
        elif "taskUnconfirmed" in result:
            outcome = "taskUnconfirmed"
        elif "pane" in result:
            outcome = "existing"
        else:
            outcome = "created"
        return dict(result, launchID=nonce, outcome=outcome)
    if len(args) == 7 and args[0] in ("prompt", "interrupt", "rename"):
        try:
            return control(*args)
        except DeliveryUnknown as error:
            return dict(outcome="uncertain", error=str(error))
        except RuntimeError as error:
            return dict(outcome="rejected", error=str(error))
    raise RuntimeError("Unknown action.")


def verified_args(args):
    if args[:1] == ["bound"]:
        if len(args) < 3 or not args[1] or args[1] != account_id():
            raise RuntimeError("This connection now reaches a different Mac or login. Refresh before continuing.")
        return args[2:]
    return args


def main(args):
    if args == ["input"]:
        return input_action()
    if args == ["snapshot"]:
        return snapshot()
    if len(args) == 2 and args[0] == "history":
        return history(args[1])
    if len(args) == 3 and args[0] == "question":
        return current_question(*args[1:])
    if len(args) == 4 and args[0] == "decision":
        _, job, kind, key = args
        explanation = decision(job, kind)["explanation"]
        route = current_question(job, key, (kind, explanation))
        if route["state"] not in ("reply", "followUp", "dialog"):
            raise RuntimeError("This question is no longer open.")
        return dict(id=job, explanation=explanation[:4000] + ("…" if len(explanation) > 4000 else ""))
    if args == ["hardware"]:
        return hardware()
    if len(args) == 4 and args[0] == "start":
        return start(*args[1:])
    raise RuntimeError("Unknown action.")


if __name__ == "__main__":
    try:
        args = verified_args(sys.argv[1:])
        if len(args) == 4 and args[0] == "attach":
            attach(*args[1:])
        else:
            print(json.dumps(main(args)))
    except RuntimeError as error:
        if sys.argv[1:2] == ["attach"] or (sys.argv[1:2] == ["bound"] and sys.argv[3:4] == ["attach"]):
            print(str(error), file=sys.stderr)
            sys.exit(1)
        print(json.dumps({"error": str(error)}))
