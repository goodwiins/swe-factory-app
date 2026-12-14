"""Synthetic data for exercising the native app without opening a real session."""
import json
import sys

if sys.argv[1:] == ["input"]:
    print(json.dumps(json.load(sys.stdin)))
    sys.exit()

jobs, agents = [], []
for n, (title, phase, status) in enumerate([
    ("Resolve overlapping document imports", "blocked", "blocked"),
    ("Refine the search results ranking", "review", "working"),
    ("Keep citations visible on small screens", "pr-open", "idle"),
    ("Restore saved filters on launch", "merged", None),
]):
    job = "2026-12-14-" + title.lower().replace(" ", "-")
    name = ["indexer", "search", "citations", "filters"][n]
    jobs.append(dict(id=job, title=title, phase=phase, live=True, repo="example",
                     round=2, issue="DEV-" + str(204 + n), home="studio", lease="other",
                     pr=54 if n == 2 else None, ci="pass" if n == 2 else "",
                     hold="Select a worktree before continuing." if not n else ""))
    if status:
        agents.append(dict(id="w%d:p1" % (n + 1), name=name, kind="Claude Code" if n == 1 else "Codex",
                           workspace=name, job=job, proof="0" * 64, status=status, focused=False))
print(json.dumps(dict(host="Studio", link="This Mac", chip="Apple M5 Pro", source="live",
                      ram=24 * 2 ** 30, free=48, jobs=jobs, agents=agents,
                      projects=["example"], recordError=False)))
