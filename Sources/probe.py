"""One Mac's snapshot, or one explicit Herdr action. Also runs over SSH stdin.

Keep this standalone for the system Python on the other Mac. No daemon, no
terminal reads, no Factory writes. The dashboard owns live jobs and PR checks.
"""
import datetime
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
import unicodedata

ROOT = Path.home() / ".claude/factory"
HERDR = next((str(p) for p in (Path.home() / ".local/bin/herdr", Path("/opt/homebrew/bin/herdr"),
                                Path("/usr/local/bin/herdr")) if os.access(p, os.X_OK)), None)
JOB = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}-[a-z0-9][a-z0-9-]{0,79}")
PANE = re.compile(r"w[A-Za-z0-9]{1,20}:p[A-Za-z0-9]{1,20}")
REPO = re.compile(r"[a-z0-9][a-z0-9-]{0,39}")
CAP = 2 * 1024 * 1024


def read_record(*parts):
    """Only bounded, regular, unlinked-to-elsewhere files below Factory."""
    try:
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        fd = os.open(ROOT, flags)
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
            doc = json.loads(raw) if len(raw) <= CAP else None
            return doc if isinstance(doc, dict) else None
    except (OSError, ValueError, RecursionError):
        return None


def names(folder):
    try:
        fd = os.open(ROOT / folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            return os.listdir(fd)
        finally:
            os.close(fd)
    except OSError:
        return []


def text(value, limit=150):
    return " ".join(value.split())[:limit] if isinstance(value, str) else ""


def number(value):
    return int(value) if re.fullmatch(r"[0-9]{1,9}", str(value)) else None


def metric(*args):
    try:
        return subprocess.check_output(args, text=True, timeout=2, stderr=subprocess.DEVNULL).strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def hardware():
    memory = metric("/usr/sbin/sysctl", "-n", "hw.memsize")
    free = re.search(r"percentage:\s*(\d+)%", metric("/usr/bin/memory_pressure", "-Q"))
    link = "This Mac"
    if os.getenv("SSH_CONNECTION"):
        peer = os.environ["SSH_CONNECTION"].split()[0]
        route = metric("/sbin/route", "-n", "get", peer)
        dev = re.search(r"interface: (\w+)", route)
        ports = metric("/usr/sbin/networksetup", "-listallhardwareports")
        label = "SSH"
        if dev:
            device = dev[1]
            port = re.search(r"Hardware Port: (.+)\nDevice: " + re.escape(device) + r"\n", ports)
            medium = port[1] if port else "SSH"
            label = ("Thunderbolt" if medium.startswith("Thunderbolt") else medium) + " · " + device
        link = label
    host = metric("/usr/sbin/scutil", "--get", "LocalHostName") or socket.gethostname().split(".")[0]
    chip = metric("/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string")
    return dict(host=host, chip=chip, ram=int(memory) if memory.isdigit() else 0,
                free=int(free[1]) if free else None, link=link)


def dashboard_json(path, port):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=6)
    try:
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


def decision(job, kind, port=9417):
    if not JOB.fullmatch(job) or kind not in ("defect", "policy"):
        raise RuntimeError("Check this decision in the owner session.")
    data = dashboard_json("/api/jobs/" + job + "/artifact/decision", port) or {}
    body = data.get("text")
    if data.get("key") == "decision" and isinstance(body, str):
        lines = body.splitlines()
        if len(lines) >= 3 and lines[0].strip() == "ESCALATE" and lines[1].strip() == "KIND: " + kind.upper():
            section = re.search(r"(?ms)^## For the human[ \t]*\n(.*?)(?=^## |\Z)", body)
            if section and section[1].strip():
                explanation = section[1].strip()
                return dict(id=job, explanation=explanation[:4000] + ("…" if len(explanation) > 4000 else ""))
    raise RuntimeError("No matching decision on this Mac. Check the owner session.")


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
        return dict(cache, branch=None)
    return cache


def cached_rows():
    for job in names("jobs"):
        if JOB.fullmatch(job):
            cache = job_cache(job)
            if cache:
                yield dict(cache, id=job, title=cache.get("pr_title") or cache.get("request"))


def shared_identity(row, source, issue):
    # Dashboard rows omit branch and creation time. Read only this Mac's
    # corresponding cache, and never put the branch into the snapshot.
    if not issue or row.get("group") == "live-only" or row.get("linear") != issue:
        return None, None
    cache = row if source == "offline" else job_cache(row["id"])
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


def job_row(row, source):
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
    identity, updated = shared_identity(row, source, issue)
    checks = checks if isinstance(checks, dict) else {}
    waits = [dict(job=w["job"], kind=text(w.get("kind"), 64)) for w in objects(row.get("waits_on"))[:100]
             if isinstance(w.get("job"), str) and JOB.fullmatch(w["job"])]
    owner = row.get("lease") if isinstance(row.get("lease"), dict) else {}
    return dict(id=row["id"], title=text(row.get("title")), phase=text(row.get("phase")) or "unknown",
                identity=identity, updatedAt=updated,
                escalation=text(row.get("kind"), 40) if row.get("phase") == "escalated" else "",
                maxRounds=number(row.get("max_rounds")), age=number(row.get("age_s")),
                cacheAge=number(row.get("cache_age_s")), heartbeat=number(row.get("lease_beat_age_s")),
                leaseHost=text(owner.get("host")), dependencies=waits,
                checks=check_rows(checks), moreChecks=number(checks.get("more")),
                repo=text(row.get("repo")), issue=issue, issueURL=linear_url if linked else None,
                pr=pr, prURL=url if valid else None, ci=text(ci), round=number(row.get("round")),
                hold=text(row.get("hold"), 320), home=text(row.get("home")),
                live=source == "live" and row.get("live") is True, lease=text(row.get("lease_state")))


def herdr(*args, timeout=4):
    if not HERDR:
        raise RuntimeError("Herdr is not installed.")
    try:
        out = subprocess.run([HERDR, *args], timeout=timeout, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True)
        doc = json.loads(out.stdout) if len(out.stdout) <= 4 * CAP else {}
        if isinstance(doc, dict) and isinstance(doc.get("result"), dict) and not doc.get("error"):
            return doc["result"]
    except (OSError, subprocess.SubprocessError, ValueError, RecursionError):
        pass
    raise RuntimeError("Herdr did not confirm the request.")


def sessions():
    doc = read_record("job-sessions.json")
    if doc is None and not (ROOT / "job-sessions.json").exists():
        return {}, False
    jobs = (doc or {}).get("jobs")
    if not isinstance(jobs, dict) or doc.get("version") != 1:
        return {}, True
    records = {key: (entry["agent"], entry.get("workspace_id")) for key, entry in jobs.items()
               if JOB.fullmatch(key) and isinstance(entry, dict) and isinstance(entry.get("agent"), str)
               and re.fullmatch(r"fjob-[a-z0-9-]{1,27}", entry["agent"])
               and isinstance(entry.get("workspace_id"), str)}
    return records, len(records) != len(jobs)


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
                changeSequence=seq if type(seq) is int and 0 < seq < 2**64 else None,
                launchPending=agent.get("launch_pending") is True)


def inventory(records):
    raw = herdr("agent", "list").get("agents")
    spaces = herdr("workspace", "list").get("workspaces")
    if not isinstance(raw, list) or not isinstance(spaces, list):
        raise RuntimeError("Unexpected Herdr version.")
    labels = {w["workspace_id"]: w.get("label") for w in spaces
              if isinstance(w, dict) and isinstance(w.get("workspace_id"), str)}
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
        reference = session.get("value") if isinstance(session, dict) else None
        identity = [pane, wid, label, name, kind, a.get("terminal_id"), reference, job]
        proof = hashlib.sha256(json.dumps(identity).encode()).hexdigest()
        agents.append(dict(id=pane, name=name, kind=kind or "Agent", status=state,
                           workspace=label or wid, job=job, proof=proof, focused=a.get("focused") is True,
                           **activity_fields(a, state)))
    return agents


def projects():
    result = {}
    for file in names("repos"):
        if not file.endswith(".json") or not REPO.fullmatch(file[:-5]):
            continue
        profile = read_record("repos", file) or {}
        path = profile.get("path")
        if isinstance(path, str) and path.startswith(("/", "~/")) and "\x00" not in path and profile.get("name", file[:-5]) == file[:-5]:
            folder = Path(path).expanduser()
            if folder.is_dir():
                result[file[:-5]] = str(folder)
    return result


def snapshot():
    data = dashboard()
    source = data["source"] if data else "offline"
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
    if data and isinstance(data.get("command"), dict) and data["command"].get("status") == "loading":
        source = "loading"
    return dict(hardware(), source=source, jobs=list(jobs.values()), agents=agents,
                projects=sorted(projects()), herdrError=error, recordError=record_error)


def focus(proof):
    records, _ = sessions()
    matches = [a for a in inventory(records) if a["proof"] == proof]
    if len(matches) != 1:
        raise RuntimeError("Agent changed. Refresh and select it again.")
    pane = matches[0]["id"]
    agent = herdr("agent", "focus", pane).get("agent")
    if not isinstance(agent, dict) or agent.get("pane_id") != pane:
        raise RuntimeError("Herdr did not confirm focus.")
    return {"message": "Focused " + pane + " in Herdr."}


def start(kind, project, nonce):
    if kind not in ("codex", "claude"):
        raise RuntimeError("Choose Codex or Claude Code.")
    cwd = str(Path.home()) if project == "_" else projects().get(project)
    if not cwd:
        raise RuntimeError("Project is unavailable on this Mac.")
    if not re.fullmatch(r"[a-f0-9]{12}", nonce):
        raise RuntimeError("Invalid launch ID.")
    name = "desk-" + kind + "-" + nonce
    agents = herdr("agent", "list").get("agents")
    spaces = herdr("workspace", "list").get("workspaces")
    if not isinstance(agents, list) or not isinstance(spaces, list):
        raise RuntimeError("Could not check for a previous launch.")
    if any(isinstance(a, dict) and a.get("name") == name for a in agents):
        return {"message": name + " already running. No duplicate started."}
    if any(isinstance(w, dict) and w.get("label") == name for w in spaces):
        return {"message": "Workspace " + name + " exists. Check it in Herdr. No new workspace created."}
    try:
        created = herdr("workspace", "create", "--label", name, "--cwd", cwd, "--no-focus")
        root_pane = created.get("root_pane")
        pane = root_pane.get("pane_id") if isinstance(root_pane, dict) else None
        if not isinstance(pane, str) or not PANE.fullmatch(pane):
            raise RuntimeError()
        started = herdr("agent", "start", name, "--kind", kind, "--pane", pane, "--timeout", "30000", timeout=35)
        agent = started.get("agent")
        if not isinstance(agent, dict) or agent.get("pane_id") != pane or agent.get("name") != name:
            raise RuntimeError()
    except RuntimeError:
        raise RuntimeError("Start unconfirmed. Check " + name + " in Herdr before retrying.") from None
    return {"message": "Started " + name + " in Herdr."}


def main(args):
    if args == ["snapshot"]:
        return snapshot()
    if len(args) == 2 and args[0] == "history":
        return history(args[1])
    if len(args) == 3 and args[0] == "decision":
        return decision(*args[1:])
    if args == ["hardware"]:
        return hardware()
    if len(args) == 2 and args[0] == "focus":
        return focus(args[1])
    if len(args) == 4 and args[0] == "start":
        return start(*args[1:])
    raise RuntimeError("Unknown action.")


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1:])))
    except RuntimeError as error:
        print(json.dumps({"error": str(error)}))
