"""Check the probe against a sibling dashboard checkout using only sample jobs."""
import json
from pathlib import Path
import sys
import tempfile
import threading
from unittest.mock import Mock


def check(engine):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
    sys.path.insert(0, str(engine / "ui"))
    import probe
    from factory_ui import paths, server

    jobs = ("A", "GOO-1234", "Example.2", "2026-12-14-sample_demo", "2026-01-01-example-job", "x" * 121)
    for invalid in ("", "x" * 122, "-leading", ".hidden", "../escape", "a b", "a/b", "name?query", "é"):
        assert not probe.JOB.fullmatch(invalid) and not paths.JOB_RE.fullmatch(invalid), invalid

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for job in jobs:
            folder = root / "jobs" / job
            folder.mkdir(parents=True)
            cache = {"phase": "review", "verdicts": {"1": {"code": {"verdict": "PASS"}}}}
            (folder / "job.json").write_text(json.dumps({"id": job, "cache": cache}))
            (folder / "decision.md").write_text("ESCALATE\nKIND: POLICY\n## For the human\nSample\n")

        # Disable external commands and PR checks. Serve the actual API on a random loopback port.
        runner = Mock()
        runner.get.return_value = {"status": "offline"}
        with server.make_server(root, 0, runner=runner, checks=Mock()) as http:
            port = http.server_address[1]
            thread = threading.Thread(target=http.serve_forever)
            thread.start()
            try:
                assert {row["id"] for row in probe.dashboard(port)["rows"]} == set(jobs)
                for job in jobs:
                    history = probe.history(job, port)
                    assert history["rounds"][0]["reviews"][0]["state"] == "PASS", job
                    assert probe.decision(job, "policy", port)["explanation"] == "Sample", job
            finally:
                http.shutdown()
                thread.join()
    print("Dashboard passed: sample job list, review history and policy decisions")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not (Path(sys.argv[1]) / "ui/factory_ui/server.py").is_file():
        sys.exit("Pass the path to the SWE Factory engine checkout.")
    check(Path(sys.argv[1]).resolve())
