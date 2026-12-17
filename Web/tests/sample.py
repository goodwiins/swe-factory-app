"""Two synthetic Mac snapshots. Never load the user's jobs or Herdr."""
import json


def machine(name, chip, size, free):
    return dict(host=name, chip=chip, ram=size * 2**30, free=free, link="",
                projects=[], source="live", jobs=[], agents=[], recordError=False)


mini = machine("Mac mini", "Apple M4 Pro", 48, 63)
book = machine("MacBook Pro", "Apple M3 Max", 36, 42)


def ticket(mac, number, title, repo, phase, state, agent, runtime, pr=None, ci=""):
    job = "job-" + str(number)
    mac["jobs"].append(dict(
        id=job, issue="DEV-" + str(number), title=title, repo=repo, phase=phase,
        round=2 if phase == "review" else None, live=True, home=mac["host"],
        lease="mine", hold="", ci=ci, pr=pr, checks=[
            dict(workflow="CI", name="Integration tests", state=ci),
            dict(workflow="CI", name="Type check", state="pass")
        ] if ci else [], escalation="policy" if phase == "escalated" else None))
    if state:
        mac["agents"].append(dict(id="w%d:p1" % number, name=agent, kind=runtime, status=state,
                                  job=job, workspace=agent, proof="private-test-proof", focused=False))


ticket(mini, 428, "Add incremental indexing for large repositories", "search", "build", "working", "indexer", "Codex")
ticket(book, 425, "Resolve conflicting workspace permissions", "platform", "escalated", "blocked", "permissions", "Claude Code")
book["jobs"][-1].update(
    issueURL="https://linear.app/demo/issue/DEV-425",
    ownerDecision=dict(state="reply", key="b"*64, thread="fac70a11-8c65-483a-8ad6-c0863f0aa15c"))
ticket(mini, 422, "Keep filters in sync across tabs", "console", "pr-open", "done", "filters", "Codex", 218, "pass")
ticket(book, 418, "Restore recent projects on launch", "desktop", "build", None, "", "")
ticket(book, 431, "Review the offline cache migration", "desktop", "review", "working", "cache-review", "Claude Code")
ticket(mini, 427, "Fix flaky webhook delivery tests", "platform", "pr-open", "idle", "webhooks", "Codex", 224, "fail")
ticket(book, 417, "Group citations by source", "search", "review", "idle", "citations", "Claude Code")
ticket(mini, 430, "Stream build logs to the activity feed", "console", "build", "working", "streaming", "Codex")
print(json.dumps([mini, book]))
