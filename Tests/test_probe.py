"""Synthetic Factory trees and Herdr. Never run a live agent or installed helper."""
import io
import json
import socket
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest
import threading
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
import probe


read_api = probe.dashboard
read_hardware = probe.hardware
JOB = "2026-12-14-fix-search"
NAME = "fjob-fix-search-abcd"
NONCE = "0123456789ab"


class InputTransportTest(unittest.TestCase):
    def test_socket_context(self):
        with patch.dict(os.environ, {"HOME": "/tmp/home", "HERDR_CONFIG_PATH": "/tmp/custom.toml"}, clear=True):
            self.assertEqual(probe.herdr_socket(), "/tmp/home/.config/herdr/herdr.sock")
            os.environ.update(XDG_CONFIG_HOME="/tmp/config", HERDR_SESSION="desk")
            self.assertEqual(probe.herdr_socket(), "/tmp/config/herdr/sessions/desk/herdr.sock")
            os.environ["HERDR_SOCKET_PATH"] = "/tmp/override.sock"
            self.assertEqual(probe.herdr_socket(), "/tmp/override.sock")

    def test_text_never_enters_argv_or_retries(self):
        for op, key in [("prompt", "text"), ("rename", "name")]:
            with self.subTest(op=op), patch.object(probe, "HERDR", "fixture"), \
                    patch.object(probe.subprocess, "run") as process, \
                    patch.object(socket, "socket") as connect:
                conn = connect.return_value.__enter__.return_value
                stream = conn.makefile.return_value.__enter__.return_value
                stream.readline.return_value = b'{"id":"different","result":{"agent":{"pane_id":"w1:p1"}}}\n'
                with self.assertRaises(RuntimeError):
                    probe.herdr("agent", op, "w1:p1", "private")
                process.assert_not_called()
                conn.sendall.assert_called_once()
                data = json.loads(conn.sendall.call_args[0][0])
                self.assertEqual(data["params"], {"target": "w1:p1", key: "private"})


class ProbeTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        home = patch.dict(os.environ, HOME=str(self.root / "home"))
        home.start()
        self.addCleanup(home.stop)
        self.agents = [dict(name=NAME, workspace_id="wB", pane_id="wB:p1", terminal_id="term_2",
                            agent_status="working", agent="claude", agent_session={"value": "secret"})]
        self.spaces = [dict(workspace_id="wB", label=NAME)]
        self.records = {JOB: dict(agent=NAME, workspace_id="wB")}
        self.put("job-sessions.json", dict(version=1, jobs=self.records))
        self.calls = []
        for key, value in (("ROOT", self.root), ("dashboard", lambda: None),
                           ("hardware", lambda: {}), ("herdr", self.fake)):
            p = patch.object(probe, key, value)
            p.start()
            self.addCleanup(p.stop)

    def put(self, name, data):
        path = self.root / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text(json.dumps(data))
        return path

    def fake(self, *args, **kwargs):
        self.calls.append(args)
        if args == ("agent", "list"):
            return {"agents": self.agents}
        if args == ("workspace", "list"):
            return {"workspaces": self.spaces}
        if args[:2] in (("agent", "get"), ("agent", "focus")):
            return {"agent": next(agent for agent in self.agents if agent["pane_id"] == args[2])}
        if args[0] == "agent" and args[1] in ("prompt", "send-keys", "rename"):
            return {"agent": {"pane_id": args[2]}}
        if args[:2] == ("workspace", "create"):
            self.spaces.append(dict(label=args[3], workspace_id="w2"))
            return {"root_pane": {"pane_id": "w2:p1"}}
        if args[:2] == ("agent", "start"):
            return {"agent": self.launched(args[2], args[4])}
        self.fail(args)

    def launched(self, name, kind="codex"):
        return dict(name=name, agent=kind, workspace_id="w2", pane_id="w2:p1", terminal_id="term_1234",
                    agent_status="idle", state_change_seq=1, interactive_ready=True, launch_pending=False,
                    agent_session={"value": "original"})

    def add_independent(self, state="idle"):
        self.spaces.append(dict(workspace_id="wA", label="Notes"))
        agent = dict(name="notes", workspace_id="wA", pane_id="wA:p1", terminal_id="term_123a",
                     agent_status=state, interactive_ready=True, agent="codex", agent_session={"kind": "codex", "value": "sample"})
        self.agents.append(agent)
        return agent

    def test_control_revalidates_identity_state_and_factory_association(self):
        raw = self.add_independent()
        agent = probe.inventory(probe.sessions()[0])[1]
        self.assertTrue(agent["controlReady"])
        self.assertNotIn("terminal", agent)
        text = "--literal $(touch /tmp/no);\nSecond line."
        args = ("Sample", agent["id"], agent["proof"])
        with patch.object(probe, "hostname", return_value="Sample"):
            probe.control("prompt", *args, "idle", "", text)
            self.assertEqual(self.calls[-1], ("agent", "prompt", agent["id"], text))
            probe.control("rename", *args, "idle", "", "sample-review")
            self.assertEqual(self.calls[-1], ("agent", "rename", agent["id"], "sample-review"))
            for name in ("Review", "aB", "1review", "_review", "fjob-reserved", "factory", "factory-2",
                         "merge", "review", "a" * 33):
                with self.subTest(name=name), self.assertRaises(RuntimeError):
                    probe.control("rename", *args, "idle", "", name)
            self.assertEqual(sum(call[:2] == ("agent", "rename") for call in self.calls), 1)
            raw["agent_status"] = "working"
            with self.assertRaisesRegex(RuntimeError, "state changed"):
                probe.control("prompt", *args, "idle", "", text)
            probe.control("interrupt", *args, "working", "", "")
            self.assertEqual(self.calls[-1], ("agent", "send-keys", agent["id"], "esc"))
            raw["agent_status"] = "blocked"
            with self.assertRaisesRegex(RuntimeError, "blocked"):
                probe.control("interrupt", *args, "working", "", "")
            raw["agent_status"] = "idle"
            for key, value in (("terminal_id", "term_f00"), ("agent_session", {"value": "replaced"})):
                original = raw[key]
                raw[key] = value
                with self.assertRaisesRegex(RuntimeError, "Agent changed"):
                    probe.selected_agent(*args)
                raw[key] = original
            with self.assertRaisesRegex(RuntimeError, "target Mac changed"):
                probe.selected_agent("Wrong Mac", *args[1:])
            self.put("job-sessions.json", dict(version=1, jobs={JOB: dict(agent="fjob-different", workspace_id="wA")}))
            with self.assertRaises(RuntimeError):
                probe.selected_agent(*args)
            managed = probe.inventory(probe.sessions()[0])[1]
            self.assertFalse(managed["controlReady"])
            with self.assertRaisesRegex(RuntimeError, "Only independent"):
                probe.selected_agent("Sample", managed["id"], managed["proof"])

    def hold(self, session, job="GOO-7", **change):
        lease = dict(session=session, host="studio", beat=time.time(), expires=time.time() + 7200)
        lease.update(change.pop("lease", {}))
        self.put("jobs/" + job + "/job.json", dict(id=job, cache=dict(dict(phase="build", lease=lease), **change)))

    def notes(self, **kwargs):
        rows = probe.inventory(probe.sessions()[0], **kwargs)
        return next(row for row in rows if row["id"] == "wA:p1")

    def test_factory_loops_are_managed(self):
        raw = self.add_independent()
        self.assertFalse(self.notes()["managed"])
        for name in ("factory", "factory-2", "factory-4", "merge", "review", "Review", "fjob-x"):
            for field, target in (("name", raw), ("label", self.spaces[-1])):
                with self.subTest(name=name, field=field), patch.dict(target, {field: name}):
                    row = self.notes()
                    self.assertTrue(row["managed"])
                    self.assertFalse(row["controlReady"])
        for name in ("factory-notes", "review-notes", "merged", "refactory"):
            with self.subTest(name=name), patch.dict(raw, name=name):
                self.assertTrue(self.notes()["controlReady"])

    @patch.dict(os.environ, FACTORY_HOST="studio")
    @patch.object(probe, "hostname", return_value="Sample")
    def test_session_driving_a_job_without_a_record_is_managed(self, hostname):
        raw = self.add_independent("working")
        before = self.notes()
        for holder in ("sample", "SAMPLE", "codex-sample"):
            with self.subTest(holder=holder):
                self.hold(holder)
                row = self.notes()
                self.assertTrue(row["managed"])
                self.assertNotEqual(row["proof"], before["proof"])
                for proof in (before["proof"], row["proof"]):
                    with self.assertRaises(RuntimeError):
                        probe.control("interrupt", "Sample", raw["pane_id"], proof, "working", "", "")
        # A lapsed lease still names the session. A finished job or a handoff does not.
        self.hold("sample", lease=dict(beat=1, expires=2))
        self.assertTrue(self.notes()["managed"])
        for change in (dict(phase="merged"), dict(lease=dict(handoff=True)), dict(lease=dict(session="other"))):
            with self.subTest(change=change):
                self.hold("sample", **change)
                self.assertTrue(self.notes()["controlReady"])
        self.assertFalse(any(call[:2] == ("agent", "send-keys") for call in self.calls))

    @patch.dict(os.environ, FACTORY_HOST="studio")
    def test_unidentified_agent_waits_for_a_matched_lease(self):
        raw = self.add_independent()
        raw["agent_session"] = None
        self.assertTrue(self.notes()["controlReady"])
        self.hold("codex-elsewhere")
        self.assertTrue(self.notes()["managed"])
        self.assertTrue(self.notes(fresh="wA:p1")["controlReady"])
        self.hold("anon-studio-123")
        self.assertTrue(self.notes()["managed"])
        for change in (dict(session="claude-session"), dict(host="laptop"), dict(beat=1)):
            with self.subTest(change=change):
                self.hold("codex-elsewhere", lease=change)
                self.assertTrue(self.notes()["controlReady"])
        # Another agent in Herdr accounts for this holder.
        self.agents[0].update(agent="codex", agent_session={"value": "elsewhere"})
        self.hold("codex-elsewhere")
        self.assertTrue(self.notes()["controlReady"])

    def test_recent_unreadable_job_record_locks_agents(self):
        self.add_independent()
        path = self.put("jobs/GOO-7/job.json", {})
        path.write_text("{")
        self.assertTrue(self.notes()["managed"])
        self.assertTrue(self.notes(fresh="wA:p1")["controlReady"])
        os.utime(path, (1, 1))
        self.assertTrue(self.notes()["controlReady"])
        path.unlink()
        self.assertTrue(self.notes()["controlReady"])

    def test_unreadable_jobs_folder_locks_agents(self):
        self.add_independent()
        self.hold("other")
        self.assertTrue(self.notes()["controlReady"])
        jobs = probe.ROOT / "jobs"
        jobs.chmod(0)
        try:
            self.assertIsNone(probe.lease_sessions())
            self.assertTrue(self.notes()["managed"])
            self.assertTrue(self.notes(fresh="wA:p1")["controlReady"])
        finally:
            jobs.chmod(0o700)
        self.assertTrue(self.notes()["controlReady"])
        # Herdr can run without Factory, so a missing folder locks nothing.
        jobs.rename(probe.ROOT / "moved")
        self.assertEqual(probe.lease_sessions(), (set(), set()))
        self.assertTrue(self.notes()["controlReady"])

    @patch.object(probe, "hostname", return_value="Sample")
    def test_lease_taken_during_verification_stops_the_action(self, hostname):
        raw = self.add_independent()
        selected = self.notes()

        def claim(*args, **kwargs):
            if args[:2] == ("agent", "get"):
                self.hold("sample")
            return self.fake(*args, **kwargs)

        with patch.object(probe, "herdr", claim), self.assertRaisesRegex(RuntimeError, "ownership changed"):
            probe.control("prompt", "Sample", raw["pane_id"], selected["proof"], "idle", "", "sample")
        self.assertFalse(any(call[:2] == ("agent", "prompt") for call in self.calls))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_task_text_cannot_be_an_owner_answer(self, hostname):
        self.add_independent()
        selected = self.notes()
        for value in ("owner: GOO-7 yes", "Owner:GOO-7 yes", " \tOWNER \t: GOO-7\nyes", "\n\nowner: anything"):
            with self.subTest(value=value):
                with self.assertRaisesRegex(RuntimeError, "your answer"):
                    probe.control("prompt", "Sample", "wA:p1", selected["proof"], "idle", "", value)
                with self.assertRaisesRegex(RuntimeError, "your answer"):
                    probe.start("codex", "demo", NONCE, host="Sample", initial=value)
        self.assertFalse(any(call[:2] in (("agent", "prompt"), ("workspace", "create")) for call in self.calls))
        for value in ("Find the owner: check the notes", "Ownership: explain it", "Notes\nowner: Sample"):
            self.assertEqual(probe.prompt_text(value), value)

    def test_unreadable_ownership_disables_controls_and_launch(self):
        with patch.object(probe, "read_record", return_value=None), \
             patch.object(os, "lstat", side_effect=PermissionError), \
             patch.object(probe, "hostname", return_value="Sample"):
            self.assertEqual(probe.sessions(), ({}, True))
            with self.assertRaisesRegex(RuntimeError, "ownership"):
                probe.selected_agent("Sample", "wA:p1", "unused")
            with self.assertRaisesRegex(RuntimeError, "ownership"):
                probe.start("codex", "demo", NONCE, host="Sample")
            self.assertFalse(self.calls)

    def test_herdr_only_capabilities_and_snapshot_privacy(self):
        self.agents.clear()
        (self.root / "job-sessions.json").unlink()
        raw = self.add_independent()
        canary = "OUT-CANARY"
        raw.update(terminal_title=canary, terminal_title_stripped=canary, output=canary,
                   agent_session={"value": canary}, last_prompt=canary)
        snapshot = probe.snapshot()
        self.assertEqual(snapshot["probeVersion"], 1)
        self.assertEqual(snapshot["capabilities"], ["agentControls", "terminalV1"])
        self.assertNotIn(canary, json.dumps(snapshot))
        self.assertNotIn("terminal_id", json.dumps(snapshot))
        self.assertEqual(self.calls, [("agent", "list"), ("workspace", "list")])
        self.assertEqual(list(self.root.iterdir()), [])
        self.put("job-sessions.json", dict(version=2, jobs={}))
        self.assertEqual(probe.snapshot()["capabilities"], [])
        with patch.object(probe, "herdr", side_effect=RuntimeError("Herdr unavailable")):
            self.assertEqual(probe.snapshot()["capabilities"], [])

    def test_attach_uses_resolved_executable_and_rejects_non_tty(self):
        raw = self.add_independent("working")
        agent = probe.inventory(probe.sessions()[0])[1]
        args = ("Sample", agent["id"], agent["proof"])
        with patch.object(probe, "hostname", return_value="Sample"), patch.object(probe, "HERDR", "/mock/herdr"):
            with patch.object(probe.os, "isatty", return_value=False), patch.object(probe.os, "execv") as launch:
                with self.assertRaisesRegex(RuntimeError, "live terminal"):
                    probe.attach(*args)
                launch.assert_not_called()
            with patch.object(probe.os, "isatty", return_value=True), patch.object(probe.os, "execv") as launch, \
                    patch.object(probe.os, "write") as marker:
                probe.attach(*args)
                marker.assert_called_once_with(1, b"\x1efactory-pty-v1:" + agent["proof"].encode() + b"\x1f")
                launch.assert_called_once_with("/mock/herdr", ["/mock/herdr", "terminal", "attach", raw["terminal_id"]])

    def test_fifty_mid_check_changes_never_dispatch(self):
        raw = self.add_independent()
        raw["state_change_seq"] = 17
        changes = [dict(terminal_id="term_789"), dict(agent_session={"value": "next"}),
                   dict(state_change_seq=19), dict(agent_status="blocked"), dict(launch_pending=True),
                   dict(pane_id="wA:p9"), dict(workspace_id="wZ"), dict(name="replacement"),
                   dict(agent="claude"), dict(ownership=True)]
        for trial in range(50):
            action = ("prompt", "interrupt", "rename", "attach", "prompt")[trial // 10]
            raw["agent_status"] = "working" if action == "interrupt" else "idle"
            self.put("job-sessions.json", dict(version=1, jobs=self.records))
            selected = probe.inventory(probe.sessions()[0])[1]
            change = changes[trial % len(changes)]

            def race(*args, **kwargs):
                if args[:2] == ("agent", "get"):
                    if "ownership" in change:
                        self.put("job-sessions.json", dict(version=1, jobs={JOB: dict(agent=NAME, workspace_id="wA")}))
                        return {"agent": raw}
                    return {"agent": dict(raw, **change)}
                return self.fake(*args, **kwargs)

            with self.subTest(trial=trial), patch.object(probe, "hostname", return_value="Sample"), \
                    patch.object(probe, "herdr", race), patch.object(probe.os, "execv") as launch, \
                    patch.object(probe.os, "write") as marker:
                target = ("Sample", selected["id"], selected["proof"])
                with self.assertRaisesRegex(RuntimeError, "changed"):
                    if action == "attach":
                        probe.attach(*target)
                    else:
                        probe.control(action, *target, selected["status"], "17", "" if action == "interrupt" else "sample")
                launch.assert_not_called()
                marker.assert_not_called()
        self.assertFalse(any(call[:2] in (("agent", "prompt"), ("agent", "send-keys"), ("agent", "rename"))
                             for call in self.calls))

    def test_initial_task_is_sent_only_to_new_validated_idle_agent(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        original = self.fake

        def start_double(*args, **kwargs):
            if args[:2] == ("agent", "start"):
                self.calls.append(args)
                self.agents.append(self.launched(args[2]))
                return {"agent": self.agents[-1].copy()}
            return original(*args, **kwargs)

        with patch.object(probe, "hostname", return_value="Sample"), patch.object(probe, "herdr", start_double):
            reply = probe.start("codex", "demo", NONCE, host="Sample", initial="First task")
            self.assertIn("sent its initial task", reply["message"])
            self.assertEqual(self.calls[-1], ("agent", "prompt", "w2:p1", "First task"))
            reply = probe.start("codex", "demo", NONCE, host="Sample", initial="Do not replay")
            self.assertIn("No duplicate", reply["message"])
            self.assertEqual(sum(call[:2] == ("agent", "prompt") for call in self.calls), 1)

    @patch.object(probe, "hostname", return_value="Sample")
    def test_initial_task_pins_start_receipt(self, hostname):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        for change in (dict(agent_session={"value": "replacement"}), dict(state_change_seq=2),
                       dict(terminal_id="term_999"), dict(interactive_ready=False), dict(agent_status="blocked")):
            def launch(*args, **kwargs):
                reply = self.fake(*args, **kwargs)
                if args[:2] == ("agent", "start"):
                    self.agents.append(dict(reply["agent"], **change))
                return reply

            with self.subTest(change=change), patch.object(probe, "herdr", side_effect=launch):
                self.agents, self.spaces = self.agents[:1], self.spaces[:1]
                self.calls.clear()
                result = probe.start("codex", "demo", NONCE, host="Sample", initial="synthetic")
                self.assertIn("unconfirmed", result["message"])
                self.assertFalse(any(call[:2] == ("agent", "prompt") for call in self.calls))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_initial_task_rechecks_readiness_before_dispatch(self, hostname):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        reads = 0

        def launch(*args, **kwargs):
            nonlocal reads
            reply = self.fake(*args, **kwargs)
            if args[:2] == ("agent", "start"):
                self.agents.append(reply["agent"].copy())
            if args[:2] == ("agent", "list") and len(self.agents) == 2:
                reads += 1
                if reads == 2:
                    self.agents[-1]["interactive_ready"] = False
            return reply

        with patch.object(probe, "herdr", side_effect=launch):
            reply = probe.start("codex", "demo", NONCE, host="Sample", initial="synthetic")
        self.assertEqual(reads, 2)
        self.assertIn("unconfirmed", reply["message"])
        self.assertFalse(any(call[:2] == ("agent", "prompt") for call in self.calls))

    def test_cache_keeps_fields_and_records_separate(self):
        self.put("jobs/" + JOB + "/job.json", {"cache": dict(phase="review", request="Search",
                 linear="DEV-1", pr=34, write_token="secret", pr_url="file:///secret")})
        data = probe.snapshot()
        self.assertNotIn("secret", json.dumps(data))
        self.assertEqual(data["source"], "offline")
        self.assertEqual(data["jobs"][0]["phase"], "review")
        self.assertEqual(data["agents"][0]["job"], JOB)
        self.assertEqual(data["jobs"][0]["record"], NAME)

    def test_identity_matches_across_sources_without_exposing_cache_fields_or_writing(self):
        cache = dict(linear="DEV-42", branch="feature/private-name", created="2026-12-14T10:00:00",
                     phase="blocked", updated_at=1797242400)
        path = self.put("jobs/" + JOB + "/job.json", {"id": JOB, "cache": cache})
        before = (path.stat().st_mtime_ns, path.read_bytes())
        offline = probe.snapshot()["jobs"][0]
        row = dict(id=JOB, group="cached", linear="DEV-42", repo="example", phase="merged", live=True)
        with patch.object(probe, "dashboard", return_value=dict(source="live", rows=[row])):
            live = probe.snapshot()["jobs"][0]
        self.assertRegex(live["identity"], r"^[a-f0-9]{64}$")
        self.assertEqual(offline["identity"], live["identity"])
        self.assertEqual(offline["updatedAt"], cache["updated_at"])
        self.assertEqual(live["phase"], "merged")
        self.assertNotIn("private-name", json.dumps([offline, live]))
        self.assertEqual(before, (path.stat().st_mtime_ns, path.read_bytes()))

    def test_identity_requires_complete_unambiguous_evidence(self):
        cache = dict(linear="DEV-42", branch="topic", created="2026-12-14T10:00:00")
        def identity(**changes):
            self.put("jobs/" + JOB + "/job.json", {"cache": dict(cache, **changes)})
            return probe.snapshot()["jobs"][0].get("identity")
        original = identity()
        self.assertTrue(original)
        for changes in (dict(branch="other"), dict(created="2026-12-14T10:00:01"), dict(linear="DEV-1")):
            self.assertNotEqual(original, identity(**changes))
        for changes in (dict(branch=""), dict(branch=[]), dict(created=None), dict(created="invalid"),
                        dict(linear=""), dict(linear="invalid"), dict(id="different")):
            self.assertIsNone(identity(**changes))
        self.assertEqual(probe.snapshot()["jobs"][0]["issue"], "DEV-42")
        self.put("jobs/" + JOB + "/job.json", {"cache": cache})
        for row in (dict(linear="DEV-43"), dict(linear="DEV-42", group="live-only")):
            with patch.object(probe, "dashboard", return_value=dict(source="live", rows=[dict(row, id=JOB)])):
                self.assertIsNone(probe.snapshot()["jobs"][0].get("identity"))

    def test_active_job_summary(self):
        link = "https://github.com/example/demo/actions/runs/1/job/2"
        row = dict(id=JOB, phase="escalated", kind="POLICY", age_s=45, cache_age_s=23,
                   lease_beat_age_s=8, lease=dict(host="mini", token="private"), max_rounds=4,
                   waits_on=[None, dict(job=JOB, kind="review"), dict(job="../path")],
                   checks=dict(state="fail", more=3, checks=[
                       dict(name="Build", state="fail", workflow="Swift", url=link, raw="private"),
                       dict(name="Test", url="file:///private")]))
        out = probe.job_row(row, "live")
        self.assertEqual((out["age"], out["cacheAge"], out["maxRounds"]), (45, 23, 4))
        self.assertEqual((out["leaseHost"], out["heartbeat"], out["escalation"]), ("mini", 8, "POLICY"))
        self.assertEqual(out["dependencies"], [dict(job=JOB, kind="review")])
        self.assertEqual(out["checks"][0]["url"], link)
        self.assertIsNone(out["checks"][1]["url"])
        self.assertNotIn("private", json.dumps(out))
        self.assertEqual(probe.job_row(row, "offline")["checks"], [])

    def test_selected_history_only_returns_review_fields(self):
        doc = dict(id=JOB, summary={"local": "private"}, artifacts=["private"], rounds=[
            dict(round="1", reviews=[]),
            dict(round="2", reviews=[dict(lens="code", state="pass", file="fail", mismatch=True, raw="private")],
                 verify=dict(field="verify_shadow", verdict="fail", why="failed test", raw="private"))])
        with patch.object(probe, "dashboard_json", return_value=doc) as api:
            with self.assertRaises(RuntimeError):
                probe.history("../other")
            api.assert_not_called()
            out = probe.main(["history", JOB])
            api.assert_called_once_with("/api/jobs/" + JOB, 9417)
            self.assertEqual([r["round"] for r in out["rounds"]], [2, 1])
            self.assertTrue(out["rounds"][0]["reviews"][0]["mismatch"])
            self.assertTrue(out["rounds"][0]["shadow"])
            self.assertNotIn("private", json.dumps(out))
            doc["id"] = "other"
            with self.assertRaises(RuntimeError):
                probe.history(JOB)

    def test_bounded_owner_explanation(self):
        doc = dict(key="decision", text="ESCALATE\nKIND: POLICY\n## For the human\nChoose a version.\n## Other\nprivate")
        with patch.object(probe, "dashboard_json", return_value=doc) as api:
            for job, kind in [(JOB, "sensitive"), ("../", "policy")]:
                with self.assertRaises(RuntimeError):
                    probe.decision(job, kind)
            api.assert_not_called()
            with self.assertRaises(RuntimeError):
                probe.main(["decision", JOB, "policy"])
            self.assertEqual(probe.decision(JOB, "policy")["explanation"], "Choose a version.")
            api.assert_called_once_with("/api/jobs/" + JOB + "/artifact/decision", 9417)
            with self.assertRaises(RuntimeError):
                probe.decision(JOB, "defect")

    def test_loopback_dashboard_contract(self):
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path != "/api/jobs":
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("X-Factory-UI-Version", "fixture")
                self.end_headers()
                row = dict(id=JOB, title="Test", phase="review", live=True, lease_state="stale",
                           linear="DEV-42", linear_url="https://linear.app/example/issue/DEV-42")
                self.wfile.write(json.dumps(dict(source="live", rows=[row])).encode())

        with HTTPServer(("127.0.0.1", 0), Handler) as srv:
            thread = threading.Thread(target=srv.handle_request, daemon=True)
            thread.start()
            data = read_api(srv.server_port)
            thread.join(timeout=2)
        with patch.object(probe, "dashboard", return_value=data):
            job = probe.snapshot()["jobs"][0]
        self.assertEqual((job["title"], job["phase"], job["lease"]), ("Test", "review", "stale"))
        self.assertTrue(job["live"])
        self.assertEqual(job["issueURL"], "https://linear.app/example/issue/DEV-42")

    def test_dashboard_connection_must_belong_to_this_user(self):
        uid = str(os.getuid())
        client = "p8\nu{}\nf3\nn127.0.0.1:50000->127.0.0.1:9417\n".format(uid)
        server = "p7\nu{}\nf5\nn127.0.0.1:9417->127.0.0.1:{}\n"
        for name, lsof, trusted in (
                ("same user", client + server.format(uid, 50000), True),
                ("other user visible", client + server.format(int(uid) + 1, 50000), False),
                ("server end invisible", client, False),
                ("another connection", server.format(uid, 50001), False),
                ("lsof finds nothing", probe.subprocess.CalledProcessError(1, "lsof"), False),
                ("lsof slow", probe.subprocess.TimeoutExpired("lsof", 2), False),
                ("lsof missing", FileNotFoundError(), False)):
            effect = lsof if isinstance(lsof, Exception) else None
            with self.subTest(name), \
                    patch.object(probe.subprocess, "check_output", side_effect=effect,
                                 return_value=lsof) as run, \
                    patch.object(probe.http.client, "HTTPConnection") as conn:
                conn.return_value.sock.getsockname.return_value = ("127.0.0.1", 50000)
                conn.return_value.getresponse.side_effect = OSError
                self.assertIsNone(probe.dashboard_json("/api/jobs", 9417))
                conn.return_value.connect.assert_called_once_with()
                self.assertEqual(conn.return_value.request.called, trusted)
                conn.return_value.close.assert_called_once_with()
                args = run.call_args[0][0]
                self.assertEqual(args[:2], ("/usr/sbin/lsof", "-nP"))
                self.assertIn("-iTCP@127.0.0.1:50000", args)
        with patch.object(probe.subprocess, "check_output") as run, \
                patch.object(probe.http.client, "HTTPConnection") as conn:
            conn.return_value.connect.side_effect = ConnectionRefusedError
            self.assertIsNone(probe.dashboard_json("/api/jobs", 9417))
            run.assert_not_called()
            conn.return_value.request.assert_not_called()

    def test_untrusted_issue_links_stay_plain_text(self):
        for url in ("https://example.com/issue/DEV-1", "https://linear.app/demo/issue/DEV-99", "file:///tmp"):
            row = probe.job_row(dict(id=JOB, linear="DEV-1", linear_url=url), "live")
            self.assertIsNone(row["issueURL"])
            self.assertEqual(row["issue"], "DEV-1")

    def test_live_and_api_only(self):
        link = "https://github.com/example/repo/pull/7"
        api = dict(source="live", rows=[dict(id=JOB, group="live-only", phase="pr-open", live=True,
                   pr=7, pr_url=link, lease_state="free", checks={"state": "fail"})])
        with patch.object(probe, "dashboard", return_value=api):
            job = probe.snapshot()["jobs"][0]
        self.assertEqual((job["live"], job["prURL"], job["ci"]), (True, link, "fail"))
        self.assertIsNone(probe.job_row(dict(id=JOB, pr=7, pr_url="file:///tmp"), "live")["prURL"])

    def test_unnamed_and_reused_names(self):
        other = dict(workspace_id="wC", pane_id="wC:p2", terminal_id="t3", agent="codex")
        self.agents.append(other)
        self.assertEqual(len(probe.snapshot()["agents"]), 2)
        other["name"] = NAME
        self.assertTrue(probe.snapshot()["jobs"][0]["drift"])
        self.assertTrue(all(a["job"] is None for a in probe.snapshot()["agents"]))

    def test_activity_is_bounded_and_does_not_change_focus_proof(self):
        original = probe.snapshot()["agents"][0]["proof"]
        self.agents[0].update(state_labels={"working": "  Checking\n\u202eCI\x00   " + "x" * 100, "done": "hidden"},
                              state_change_seq=2**64 - 1, launch_pending=True,
                              terminal_title="hidden", tokens={"anything": "hidden"})
        agent = probe.snapshot()["agents"][0]
        self.assertEqual(agent["activityLabel"], "Checking CI " + "x" * 68)
        self.assertEqual(agent["changeSequence"], 2**64 - 1)
        self.assertTrue(agent["launchPending"])
        self.assertNotIn("hidden", json.dumps(agent))
        self.assertEqual(original, agent["proof"])
        for seq in (True, -1, 0, 2**64, "1"):
            self.agents[0].update(state_change_seq=seq, state_labels={"working": ["bad"]}, launch_pending="true")
            item = probe.snapshot()["agents"][0]
            self.assertIsNone(item["activityLabel"])
            self.assertIsNone(item["changeSequence"])
            self.assertFalse(item["launchPending"])

    def test_factory_job_ids_across_session_cache_and_dashboard(self):
        self.add_independent()
        for job in ("A", "GOO-1234", "2026-12-14-sample_demo", "Example.2", "x" * 121):
            with self.subTest(job=job):
                self.put("job-sessions.json", dict(version=1, jobs={job: self.records[JOB]}))
                self.put("jobs/" + job + "/job.json", {"id": job, "cache": {"phase": "review"}})
                snapshot = probe.snapshot()
                self.assertFalse(snapshot["recordError"])
                self.assertIn("agentControls", snapshot["capabilities"])
                self.assertEqual(snapshot["agents"][0]["job"], job)
                self.assertFalse(snapshot["agents"][0]["controlReady"])
                self.assertTrue(snapshot["agents"][1]["controlReady"])
                self.assertIn(job, [row["id"] for row in snapshot["jobs"] if row["phase"] == "review"])
                with patch.object(probe, "dashboard", return_value=dict(source="live", rows=[
                        dict(id=job, live=True, phase="build", waits_on=[dict(job=job)])])):
                    row = probe.snapshot()["jobs"][0]
                    self.assertTrue(row["live"])
                    self.assertEqual(row["dependencies"][0]["job"], job)
                with patch.object(probe, "dashboard_json", return_value=dict(id=job, rounds=[])):
                    self.assertEqual(probe.history(job)["id"], job)

    def test_invalid_job_ids_still_fail_closed(self):
        for job in ("", "a" * 122, "-leading", ".hidden", "../escape", "a b", "a/b", "name?query", "é"):
            with self.subTest(job=job), patch.object(probe, "dashboard_json") as api:
                self.put("job-sessions.json", dict(version=1, jobs={job: self.records[JOB]}))
                self.assertTrue(probe.snapshot()["recordError"])
                with self.assertRaises(RuntimeError):
                    probe.history(job)
                with self.assertRaises(RuntimeError):
                    probe.decision(job, "policy")
                api.assert_not_called()

    @patch.object(probe, "hostname", return_value="Sample")
    def test_focus_rechecks_and_accepts_state_change(self, hostname):
        proof = probe.snapshot()["agents"][0]["proof"]
        self.agents[0]["agent_status"] = "done"
        probe.focus("Sample", "wB:p1", proof)
        self.assertEqual(self.calls[-1], ("agent", "focus", "wB:p1"))
        self.agents[0]["terminal_id"] = "t7"
        with self.assertRaises(RuntimeError):
            probe.focus("Sample", "wB:p1", proof)
        self.assertEqual(sum(c[:2] == ("agent", "focus") for c in self.calls), 1)

    def test_focus_rechecks_before_and_after_dispatch(self):
        raw = self.add_independent()
        agent = probe.snapshot()["agents"][1]
        args = ("Sample", agent["id"], agent["proof"])
        with patch.object(probe, "hostname", return_value="Sample"):
            with self.assertRaisesRegex(RuntimeError, "Mac changed"):
                probe.focus("Other", *args[1:])
            for stage in ("get", "focus"):
                for replacement in (dict(raw, terminal_id="term_cafe"), dict(raw, agent_session={"value": "new"}),
                                    dict(raw, workspace_id="wD"), dict(pane_id=agent["id"])):
                    def replace(*request, **kwargs):
                        if request[:2] == ("agent", stage):
                            return {"agent": replacement}
                        return self.fake(*request, **kwargs)

                    with self.subTest(stage=stage, replacement=replacement), patch.object(probe, "herdr", side_effect=replace) as cli:
                        with self.assertRaisesRegex(RuntimeError, "changed"):
                            probe.focus(*args)
                        self.assertEqual(sum(call.args[:2] == ("agent", "focus") for call in cli.call_args_list),
                                         int(stage == "focus"))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_replacement_in_same_pane_requires_a_new_selection(self, hostname):
        proof = probe.snapshot()["agents"][0]["proof"]
        self.agents[0]["agent_session"] = {"value": "new"}
        with self.assertRaises(RuntimeError):
            probe.focus("Sample", "wB:p1", proof)
        self.assertFalse(any(c[:2] == ("agent", "focus") for c in self.calls))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_drift_never_links_or_focuses_old_target(self, hostname):
        proof = probe.snapshot()["agents"][0]["proof"]
        self.spaces[0]["label"] = "repurposed"
        self.assertTrue(probe.snapshot()["jobs"][0]["drift"])
        with self.assertRaises(RuntimeError):
            probe.focus("Sample", "wB:p1", proof)
        self.assertEqual(self.calls[-1], ("workspace", "list"))

    def test_partial_failure_does_not_claim_drift(self):
        with patch.object(probe, "herdr", side_effect=RuntimeError("unreachable")):
            result = probe.snapshot()
        self.assertNotIn("drift", result["jobs"][0])
        self.assertEqual(result["herdrError"], "unreachable")

    def test_invalid_or_linked_records(self):
        (self.root / "job-sessions.json").write_text('{"jobs": []}')
        self.assertTrue(probe.snapshot()["recordError"])
        linked = self.put("target", dict(version=1, jobs=self.records))
        (self.root / "job-sessions.json").unlink()
        (self.root / "job-sessions.json").symlink_to(linked)
        self.assertTrue(probe.snapshot()["recordError"])
        os.link(linked, self.root / "hardlink")
        self.assertIsNone(probe.read_record("hardlink"))

    def wire(self, *args):
        payload = io.TextIOWrapper(io.BytesIO(json.dumps(args).encode()))
        with patch.object(sys, "stdin", payload), patch.object(probe, "hostname", return_value="Sample"):
            return probe.main(["input"])

    def test_checkout_rejection_creates_nothing(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        for runtime in ("codex", "claude"):
            reply = self.wire("start", runtime, "demo", NONCE, "Sample", "stale", "test")
            self.assertEqual((reply["outcome"], reply["launchID"]), ("rejected", NONCE))
            check = self.wire("recover", runtime, "demo", NONCE, "Sample")
            self.assertEqual(check["outcome"], "uncertain")
        self.assertTrue(all(c[1] == "list" for c in self.calls))

    def test_lost_reply_never_replays(self):
        profile = self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        key = probe.snapshot()["checkouts"]["demo"]
        for failure in ("create", "start", "prompt", None):
            self.agents, self.spaces = self.agents[:1], self.spaces[:1]
            self.calls.clear()
            def lost(*args, **kwargs):
                result = self.fake(*args, **kwargs)
                if args[:2] == ("agent", "start"):
                    self.agents.append(result["agent"])
                if args[1] == failure:
                    raise RuntimeError("lost response")
                return result
            with self.subTest(failure=failure), patch.object(probe, "herdr", lost):
                reply = self.wire("start", "codex", "demo", NONCE, "Sample", key, "task")
                expected = {None: "created", "prompt": "taskUnconfirmed"}.get(failure, "uncertain")
                self.assertEqual((reply["outcome"], reply["launchID"]), (expected, NONCE))
                profile.unlink()
                result = self.wire("recover", "codex", "demo", NONCE, "Sample")
                self.assertEqual(result["outcome"], "uncertain" if failure == "create" else "existing")
                self.assertEqual(sum(c[1] == "create" for c in self.calls), 1)
                self.assertEqual(sum(c[1] == "prompt" for c in self.calls), int(failure in (None, "prompt")))
                self.put("repos/demo.json", dict(name="demo", path=str(self.root)))

    def test_prompt_acknowledgement_and_preflight_are_distinct(self):
        self.add_independent()
        row = probe.snapshot()["agents"][-1]
        args = ["prompt", "Sample", row["id"], row["proof"], "idle"]
        self.assertEqual(self.wire(*args, "22", "task")["outcome"], "rejected")
        self.assertEqual(self.wire(*args, "", "task")["outcome"], "delivered")
        self.assertEqual(sum(c[1] == "prompt" for c in self.calls), 1)

    def test_project_only_launch_and_stale_checkout(self):
        folder = self.root / "checkout"
        folder.mkdir()
        self.put("repos/demo.json", dict(name="demo", path=str(folder)))
        self.put("repos/bad.json", dict(name="other", path=str(folder)))
        self.put("repos/home.json", dict(name="home", path=str(Path.home())))
        self.put("repos/missing.json", dict(name="missing", path=str(self.root / "gone")))
        self.assertEqual(probe.projects(), {"demo": str(folder.resolve())})
        folder.rmdir()
        with self.assertRaisesRegex(RuntimeError, "unavailable"):
            probe.start("codex", "demo", NONCE)
        self.assertTrue(all(c[1] == "list" for c in self.calls))

    def test_only_attested_session_can_restore_text(self):
        raw = self.add_independent()
        for session in (None, {}, {"value": " "}, {"value": 1}, {"value": "private-session"}):
            raw["agent_session"] = session
            row = probe.snapshot()["agents"][-1]
            self.assertEqual(row["sessionVerified"], session == {"value": "private-session"})
            self.assertNotIn("private-session", json.dumps(row))

    def test_registered_name_cannot_silently_move_to_another_checkout(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        key = probe.snapshot()["checkouts"]["demo"]
        folder = self.root / "different"
        folder.mkdir()
        self.put("repos/demo.json", dict(name="demo", path=str(folder)))
        with self.assertRaisesRegex(RuntimeError, "checkout changed"):
            probe.start("claude", "demo", NONCE, checkout=key)
        self.assertFalse(any(c[:2] == ("workspace", "create") for c in self.calls))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_start_and_recovery_wire_format(self, hostname):
        def send(args):
            with patch.object(sys, "stdin", io.TextIOWrapper(io.BytesIO(json.dumps(args).encode()))):
                return probe.main(["input"])
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        checkout = probe.snapshot()["checkouts"]["demo"]
        selection = ["codex", "demo", NONCE, "Sample"]
        self.assertIn("error", send(["recover"] + selection))
        self.assertFalse(any(c[:2] == ("workspace", "create") for c in self.calls))
        with self.assertRaises(RuntimeError):
            send(["recover"] + selection + ["do not send"])
        self.assertEqual(send(["start"] + selection + [checkout, ""])["confirmedLaunch"], NONCE)
        self.agents.append(self.launched("desk-codex-" + NONCE))
        self.assertEqual(send(["recover"] + selection)["pane"], "w2:p1")
        self.assertEqual(sum(c[:2] == ("workspace", "create") for c in self.calls), 1)
        self.assertFalse(any(c[:2] == ("agent", "prompt") for c in self.calls))

    def test_snapshot_only_lists_available_projects_on_this_mac(self):
        (self.root / "project").mkdir()
        (self.root / "home-link").symlink_to(self.root, target_is_directory=True)
        for name, path in (("valid", "~/project"), ("root", "/"), ("alias", "~/home-link"),
                           ("escape", "~/project/.."), ("relative", "project")):
            self.put(f"repos/{name}.json", dict(name=name, path=path))
        with patch.dict(os.environ, HOME=str(self.root)):
            self.assertEqual(probe.snapshot()["projects"], ["valid"])

    def test_older_factory_with_builtin_checkout(self):
        helper = self.root / "bin/factory"
        helper.parent.mkdir()
        helper.write_text('REPO = HOME / "development" / "sample"\nraise SystemExit(1)\n')
        directory = self.root / "development/sample"
        with patch.object(Path, "home", return_value=self.root):
            self.assertEqual(probe.projects(), {})
            (directory / ".git").mkdir(parents=True)
            self.assertEqual(probe.projects(), {"nous": str(directory.resolve())})
            self.put("repos/nous.json", dict(name="nous", path="~/missing"))
            self.assertEqual(probe.projects(), {})

    def test_both_runtimes_start_separate_unprompted_sessions(self):
        self.put("repos/project.json", dict(name="project", path=str(self.root)))
        for runtime in ("claude", "codex"):
            probe.start(runtime, "project", NONCE)
            name = "desk-" + runtime + "-" + NONCE
            self.assertEqual(self.calls[-2], ("workspace", "create", "--label", name, "--cwd", str(self.root.resolve()), "--no-focus"))
            self.assertEqual(self.calls[-1], ("agent", "start", name, "--kind", runtime, "--pane", "w2:p1", "--timeout", "30000"))
            probe.start(runtime, "project", NONCE)
            self.assertEqual(self.calls[-1], ("workspace", "list"))

    def test_bad_launch_arguments_never_reach_herdr(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        for args in (("shell", "demo", NONCE), ("codex", "../../", NONCE), ("claude", "demo", "wrong"),
                     ("codex", "_", NONCE), ("codex", "missing", NONCE)):
            with self.assertRaises(RuntimeError):
                probe.start(*args)
        self.assertEqual(self.calls, [])

    @patch.object(probe, "hostname", return_value="Sample")
    def test_prompt_requires_explicit_readiness(self, hostname):
        raw = self.add_independent()
        for kind in ("codex", "claude"):
            for state in ("idle", "done", "working", "blocked", "starting"):
                for ready in (None, False, True):
                    raw.update(agent=kind, agent_status=state)
                    raw.pop("interactive_ready", None)
                    if ready is not None:
                        raw["interactive_ready"] = ready
                    row = probe.snapshot()["agents"][-1]
                    self.assertEqual(row["interactiveReady"], ready is True)
                    self.calls.clear()
                    args = ("Sample", row["id"], row["proof"], state, "")
                    if ready and state in ("idle", "done"):
                        probe.control("prompt", *args, "test")
                        self.assertEqual(self.calls[-1][:2], ("agent", "prompt"))
                    else:
                        with self.assertRaises(RuntimeError):
                            probe.control("prompt", *args, "test")
                        self.assertFalse(any(c[:2] == ("agent", "prompt") for c in self.calls))
                    if state == "working":
                        probe.control("interrupt", *args, "")
                        self.assertEqual(self.calls[-1][:2], ("agent", "send-keys"))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_check_previous_launch_never_creates_or_sends(self, hostname):
        name = "desk-claude-" + NONCE
        def check():
            return probe.start("claude", "demo", NONCE, host="Sample", recover=True)
        self.assertIn("error", check())
        self.spaces.append(dict(workspace_id="w2", label=name))
        self.assertIn("error", check())
        self.agents.append(self.launched(name, "claude"))
        for state in ("idle", "working", "done"):
            self.agents[-1]["agent_status"] = state
            result = check()
            self.assertEqual(result["confirmedLaunch"], NONCE)
            self.assertEqual(result["pane"], "w2:p1")
            self.assertEqual(result["proof"], probe.snapshot()["agents"][-1]["proof"])
        self.agents.append(dict(self.agents[-1]))
        self.assertIn("error", check())
        self.assertTrue(all(call[1] == "list" for call in self.calls))

    def test_recovery_rechecks_uniqueness_in_the_final_inventory(self):
        name = "desk-codex-" + NONCE
        agent = self.launched(name)
        space = dict(workspace_id="w2", label=name)
        for changed in ("agent", "workspace"):
            self.calls.clear()
            self.agents, self.spaces = [agent], [space]

            def race(*args, **kwargs):
                if args == ("agent", "list") and args in self.calls:
                    if changed == "agent":
                        self.agents.append(dict(agent, pane_id="w2:p2", terminal_id="term_5678"))
                    else:
                        self.spaces.append(dict(space, workspace_id="w3"))
                return self.fake(*args, **kwargs)

            with self.subTest(changed=changed), patch.object(probe, "herdr", race):
                reply = probe.start("codex", "demo", NONCE, recover=True)
                self.assertIn("error", reply)
                self.assertNotIn("confirmedLaunch", reply)
                self.assertTrue(all(call[1] == "list" for call in self.calls))

    @patch.object(probe, "hostname", return_value="Sample")
    def test_blocked_lookup_is_inspection_only(self, hostname):
        name = "desk-claude-" + NONCE
        space = dict(workspace_id="w2", label=name)
        self.spaces.append(space)
        agent = dict(self.launched(name, "claude"), agent_status="blocked")
        self.agents.append(agent)
        def lookup():
            reply = self.wire("recover", "claude", "demo", NONCE, "Sample")
            self.assertNotIn("confirmedLaunch", reply)
            return reply

        match = lookup()
        self.assertEqual(match["outcome"], "blocked")
        self.assertEqual(match["proof"], probe.snapshot()["agents"][-1]["proof"])
        self.assertIn("error", probe.start("claude", "demo", NONCE, checkout="sample"))
        self.spaces.append(dict(space, workspace_id="w3"))
        self.assertNotIn("pane", lookup())
        self.spaces.pop()
        self.agents.append(dict(agent, pane_id="w2:p2", terminal_id="term_456"))
        self.assertNotIn("pane", lookup())
        self.agents.pop()
        agent.update(launch_pending=True)
        self.assertNotIn("pane", lookup())
        self.assertTrue(all(call[1] == "list" for call in self.calls))

    def test_no_duplicate_after_lost_start_reply(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        def lost(*args, **kwargs):
            if args[:2] == ("agent", "start"):
                raise RuntimeError()
            return self.fake(*args, **kwargs)
        with patch.object(probe, "herdr", lost), self.assertRaisesRegex(RuntimeError, "unconfirmed"):
            probe.start("claude", "demo", NONCE)
        for _ in range(3):
            reply = probe.start("claude", "demo", NONCE, initial="Never replay")
            self.assertIn("exists", reply["error"])
            self.assertNotIn("confirmedLaunch", reply)
        self.agents.append(dict(name="desk-claude-" + NONCE, workspace_id="w2", agent="claude", launch_pending=True))
        self.assertIn("error", probe.start("claude", "demo", NONCE))
        self.agents[-1] = self.launched("desk-claude-" + NONCE, "claude")
        reply = probe.start("claude", "demo", NONCE, initial="Never replay")
        self.assertEqual(reply["confirmedLaunch"], NONCE)
        self.assertFalse(any(call[:2] == ("agent", "prompt") for call in self.calls))
        self.assertEqual(sum(c[:2] == ("workspace", "create") for c in self.calls), 1)

    def test_retry_requires_unambiguous_ready_agent(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        name = "desk-codex-" + NONCE
        self.spaces = [dict(workspace_id="w2", label=name)]
        agent = self.launched(name)
        for change in (dict(agent_status="unknown"), dict(interactive_ready=False), dict(launch_pending=True),
                       dict(terminal_id=None), dict(pane_id="w9:p1"), dict(agent_status="failed")):
            with self.subTest(change=change):
                self.agents = [dict(agent, **change)]
                self.assertNotIn("confirmedLaunch", probe.start("codex", "demo", NONCE))
        self.agents = [agent, dict(agent)]
        self.assertNotIn("confirmedLaunch", probe.start("codex", "demo", NONCE))
        self.agents = [dict(agent, agent_status="working", interactive_ready=False)]
        self.assertEqual(probe.start("codex", "demo", NONCE)["confirmedLaunch"], NONCE)
        self.assertFalse(any(c[:2] == ("workspace", "create") for c in self.calls))

    def test_overlapping_launch_does_not_create_twice(self):
        self.put("repos/demo.json", dict(name="demo", path=str(self.root)))
        entered, release = threading.Event(), threading.Event()
        args = ("codex", "demo", NONCE)

        def creating(*request, **kwargs):
            if request[:2] == ("workspace", "create") and not entered.is_set():
                entered.set()
                self.assertTrue(release.wait(5))
            return self.fake(*request, **kwargs)

        with patch.object(probe, "herdr", side_effect=creating), ThreadPoolExecutor(1) as pool:
            first = pool.submit(probe.start, *args)
            try:
                self.assertTrue(entered.wait(5))
                self.assertNotIn("confirmedLaunch", probe.start(*args))
            finally:
                release.set()
            self.assertEqual(first.result()["confirmedLaunch"], NONCE)
        self.assertEqual(sum(c[:2] == ("workspace", "create") for c in self.calls), 1)


class HardwareTest(unittest.TestCase):
    def link(self, peer):
        calls = []

        def metric(*args):
            calls.append(args)
            if args[0] == "/sbin/route":
                # route(8) rejects an IPv6 destination unless the family is given.
                return "" if ":" in args[-1] and "-inet6" not in args else "  interface: bridge0"
            if args[0] == "/usr/sbin/networksetup":
                return "Hardware Port: Thunderbolt Bridge\nDevice: bridge0\nEthernet Address: 00:00:00:00:00:00\n"
            return ""

        with patch.object(probe, "metric", metric), \
                patch.dict(os.environ, {"SSH_CONNECTION": peer + " 50000 192.0.2.2 22"}):
            return read_hardware()["link"], [c for c in calls if c[0] == "/sbin/route"]

    def test_account_binding_rejects_changes_before_action_or_attachment(self):
        sample = "11223344-1234-5678-90ab-000000001234"
        def metric(*args):
            return '"IOPlatformUUID" = "' + sample + '"' if args[0] == "/usr/sbin/ioreg" else ""
        with patch.object(probe, "metric", side_effect=metric):
            account = probe.account_id()
            self.assertEqual(len(account), 64)
            self.assertNotIn(sample, json.dumps(read_hardware()))
            for action in (["input"], ["attach", "Sample", "w1:p2", "proof"]):
                args = ["bound", account] + action
                self.assertEqual(probe.verified_args(args), action)
                with patch.object(os, "getuid", return_value=os.getuid() + 1), self.assertRaises(RuntimeError):
                    probe.verified_args(args)
                with patch.object(probe, "metric", return_value=""), self.assertRaises(RuntimeError):
                    probe.verified_args(args)

    def test_return_route_for_ipv4_and_ipv6_peers(self):
        link, routes = self.link("192.0.2.1")
        self.assertEqual(link, "Thunderbolt · bridge0")
        self.assertEqual(routes, [("/sbin/route", "-n", "get", "192.0.2.1")])
        link, routes = self.link("fe80::1%bridge0")
        self.assertEqual(link, "Thunderbolt · bridge0")
        self.assertEqual(routes, [("/sbin/route", "-n", "get", "-inet6", "fe80::1%bridge0")])


if __name__ == "__main__":
    unittest.main()
