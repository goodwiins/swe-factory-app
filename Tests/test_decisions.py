"""Only disposable jobs. No network, real answers, Factory commands or credentials."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
import probe

JOB = "2026-12-14-fix-search"
ASKED = "2026-12-16T15:00:00Z"
QUESTION = "Which result should we keep?"
# Pinned helper/chat.py question_id and answer_scope for the records below.
POLICY = "fac70a11-8c65-483a-8ad6-c0863f0aa15c"
DEFECT = "fac70a11-ec3e-4d84-9844-b69b3fe4dfc3"


class DecisionTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.job = root / "jobs" / JOB
        self.job.mkdir(parents=True)
        for p in (patch.object(probe, "ROOT", root), patch.dict(os.environ, HOME=str(root), FACTORY_HOST="studio")):
            p.start()
            self.addCleanup(p.stop)
        self.cache = dict(id=JOB, repo="demo", phase="escalated", kind="POLICY", linear="DEV-34",
                          escalated_at=ASKED, asked_q="19a1cff1662d", round=3, pr=42, home="studio", pushed_head="a"*40)
        self.row = dict(id=JOB, repo="demo", phase="escalated", kind="POLICY", linear="DEV-34",
                        linear_url="https://linear.app/demo/issue/DEV-34", round=3, pr=42, home="studio", live=True)
        self.file = self.job / "decision.md"
        self.file.write_text("ESCALATE\nKIND: POLICY\n## For the human\n" + QUESTION + "\n## Private\nsecret\n")
        self.receipt = self.job / (".question-" + POLICY)
        self.receipt.touch()

    def read(self, source="live"):
        (self.job / "job.json").write_text(json.dumps(dict(id=JOB, cache=self.cache)))
        row = probe.job_row(self.row, source)
        for private in (QUESTION, "secret", ASKED, "19a1cff1662d", "a"*40, "private-answer"):
            self.assertNotIn(private, json.dumps(row))
        return row.get("ownerDecision")

    def test_exact_receipt_only(self):
        result = self.read()
        self.assertEqual((result["state"], result["thread"]), ("reply", POLICY))
        self.assertRegex(result["key"], r"^[a-f0-9]{64}$")
        self.receipt.unlink()
        self.assertIsNone(self.read())
        self.receipt.symlink_to(self.file)
        self.assertIsNone(self.read())

    def test_no_prompt_for_stale_or_unverified_rows(self):
        for source in ("offline", "cache", "loading"):
            self.assertIsNone(self.read(source))
        for field, value in dict(phase="blocked", linear="DEV-35", live=False, pr=41, round=2,
                                 kind="DEFECT", home="other", hold="paused", group="live-only",
                                 linear_url="https://example.com/issue/DEV-34").items():
            with self.subTest(field=field), patch.dict(self.row, {field: value}):
                self.assertIsNone(self.read())
        for field, value in dict(id="wrong", escalated_at="2026-12-17T01:00:00Z", pushed_head="b"*40,
                                 hold="policy", decision={"kind": "SENSITIVE"}, round=4, home="mini").items():
            with self.subTest(cache=field), patch.dict(self.cache, {field: value}):
                self.assertIsNone(self.read())
        with patch.dict(os.environ, FACTORY_HOST="other"):
            self.assertIsNone(self.read())
        self.file.write_text("ESCALATE\nKIND: POLICY\n## For the human\nA different question")
        self.assertIsNone(self.read())
        self.file.write_text("ESCALATE\nKIND: SENSITIVE\n## For the human\n" + QUESTION)
        self.assertIsNone(self.read())

    def test_current_answer_quiets_and_deferred_answer_needs_a_new_decision(self):
        first = self.read()
        scope = dict(asked=ASKED, phase="escalated", kind="POLICY", pr=42, linear="DEV-34",
                     round=3, head="a"*40, question="19a1cff1662d")
        self.cache["answered"] = dict(at="2026-12-16T15:01:00Z", scope=scope, sha="private-answer")
        self.assertEqual(self.read()["state"], "recorded")
        self.assertNotIn("thread", self.read())
        with patch.dict(scope, round=2):
            self.assertEqual(self.read(), first)
        with patch.dict(self.cache["answered"], at=ASKED):
            self.assertEqual(self.read(), first)
        with patch.dict(self.cache["answered"], deferred="missing"):
            self.assertEqual(self.read()["state"], "checking")
            self.assertNotIn("thread", self.read())
        self.cache["answered"]["deferred"] = True
        again = self.read()
        self.assertEqual((again["state"], again["thread"]), ("followUp", POLICY))
        self.assertNotEqual(again["key"], first["key"])
        self.cache["answered"]["at"] = "2026-12-16T15:03:00Z"
        self.assertNotEqual(again["key"], self.read()["key"])

    def test_draft_pr_requires_current_escalation(self):
        self.cache.update(phase="pr-open", kind=None, decision=dict(kind="DEFECT", verdict="ESCALATE", round=3))
        self.cache["asked_at"] = self.cache.pop("escalated_at")
        self.row.update(phase="pr-open", kind=None)
        self.file.write_text("ESCALATE\nKIND: DEFECT\n## For the human\n" + QUESTION)
        (self.job / (".question-" + DEFECT)).touch()
        self.assertEqual(self.read()["thread"], DEFECT)
        self.assertEqual(probe.job_row(self.row, "live")["escalation"], "DEFECT")
        self.cache["decision"]["verdict"] = "APPROVE"
        self.assertIsNone(self.read())

    def test_sensitive_and_interrupted_resolution_are_terminal_only(self):
        del self.cache["asked_q"]
        self.cache["resolve"] = {"escalated_at": ASKED}
        self.assertEqual(self.read()["state"], "resolve")
        self.assertNotIn("thread", self.read())
        del self.cache["resolve"]
        self.cache["kind"] = self.row["kind"] = "SENSITIVE"
        self.file.write_text("ESCALATE\nKIND: SENSITIVE\n## For the human\nsecret")
        self.assertEqual(self.read()["state"], "terminal")
        self.assertNotIn("thread", self.read())

    def test_explicit_recheck_before_opening(self):
        key = self.read()["key"]
        with patch.object(probe, "dashboard", return_value=dict(source="live", rows=[self.row])):
            self.assertEqual(probe.main(["question", JOB, key])["thread"], POLICY)
            self.receipt.unlink()
            with self.assertRaises(RuntimeError):
                probe.main(["question", JOB, key])

    def test_receipt_without_the_recorded_question_cannot_reopen_a_choice(self):
        key = self.read()["key"]
        dashboard = dict(source="live", rows=[self.row])
        del self.cache["asked_q"]
        with patch.object(probe, "dashboard", return_value=dashboard):
            for record in ({}, {"asked_q": None}, {"asked_q": "000000000000"}):
                with self.subTest(record=record), patch.dict(self.cache, record):
                    self.assertIsNone(self.read())
                    with self.assertRaises(RuntimeError):
                        probe.main(["question", JOB, key])

    def test_question_preview_requires_same_artifact_and_live_scope(self):
        key = self.read()["key"]
        doc = dict(key="decision", text=self.file.read_text())
        dashboard = dict(source="live", rows=[self.row])
        with patch.object(probe, "dashboard", return_value=dashboard), patch.object(probe, "dashboard_json", return_value=doc):
            action = ["decision", JOB, "policy", key]
            self.assertEqual(probe.main(action), dict(id=JOB, explanation=QUESTION))
            for command in ("bad", {"status": "loading"}, {"status": "offline"}, {"status": "answer", "running": True}):
                with patch.dict(dashboard, command=command), self.assertRaises(RuntimeError):
                    probe.main(action)
            with patch.dict(dashboard, rows=[self.row, self.row]), self.assertRaises(RuntimeError):
                probe.main(action)
            doc["text"] = doc["text"].replace(QUESTION, "Replacement question")
            with self.assertRaises(RuntimeError):
                probe.main(action)

    def test_legacy_header_and_local_dialog(self):
        self.row["kind"] = self.cache["kind"] = None
        self.assertEqual(self.read()["thread"], POLICY)
        self.assertEqual(probe.job_row(self.row, "live")["escalation"], "POLICY")
        self.row["linear"] = self.cache["linear"] = None
        self.assertEqual(self.read()["state"], "dialog")
        self.assertNotIn("thread", self.read())
        self.row["kind"] = self.cache["kind"] = "SENSITIVE"
        del self.cache["escalated_at"]
        self.assertEqual(self.read()["state"], "terminal")

    def test_inconsistent_outer_job_has_no_decision(self):
        (self.job / "job.json").write_text(json.dumps(dict(id="other", cache=self.cache)))
        self.assertIsNone(probe.job_row(self.row, "live")["ownerDecision"])

    def test_only_share_revision_for_matching_jobs(self):
        self.cache.update(rev=5, write_token="private-token")
        self.read()
        self.assertIsNone(probe.job_row(self.row, "live")["revision"])
        self.cache.update(branch="sample-branch", created=ASKED)
        self.read()
        row = probe.job_row(self.row, "live")
        self.assertEqual(row["revision"], 5)
        self.assertNotIn("private-token", json.dumps(row))

    def test_stale_dashboard_does_not_reissue_a_question(self):
        self.read()
        data = dict(source="live", rows=[self.row], command=dict(status="answer", running=True))
        with patch.object(probe, "dashboard", return_value=data), patch.object(probe, "hardware", return_value={}), \
                patch.object(probe, "inventory", return_value=[]), patch.object(probe, "sessions", return_value=({}, None)):
            snapshot = probe.snapshot()
            self.assertEqual(snapshot["source"], "loading")
            self.assertFalse(snapshot["jobs"][0]["live"])
            self.assertIsNone(snapshot["jobs"][0]["ownerDecision"])
            data["command"]["running"] = False
            self.assertEqual(probe.snapshot()["jobs"][0]["ownerDecision"]["thread"], POLICY)

    def test_live_owner_status_outranks_the_cached_reply(self):
        reply = self.read()
        with patch.dict(self.row, owner_status="decision"):
            self.assertEqual(self.read(), reply)
        # The home Mac can hold a captured choice that job.json does not show.
        for status, state in dict(captured="captured", processing="recorded", checking="checking",
                                  future="checking").items():
            with self.subTest(status=status), patch.dict(self.row, owner_status=status):
                result = self.read()
                self.assertEqual(result["state"], state)
                self.assertNotIn("thread", result)
                self.assertNotEqual(result["key"], reply["key"])
        for status in (None, "terminal", "held", "dependency"):
            with self.subTest(status=status), patch.dict(self.row, owner_status=status):
                self.assertIsNone(self.read())
        # A cached receipt cannot close a question that Factory still asks.
        scope = dict(asked=ASKED, phase="escalated", kind="POLICY", pr=42, linear="DEV-34",
                     round=3, head="a"*40, question="19a1cff1662d")
        self.cache["answered"] = dict(at="2026-12-16T15:01:00Z", scope=scope)
        with patch.dict(self.row, owner_status="decision"):
            self.assertIsNone(self.read())
        with patch.dict(self.row, owner_status="processing"):
            self.assertEqual(self.read()["state"], "recorded")

    def test_live_owner_status_keeps_terminal_decisions_in_the_terminal(self):
        self.cache["kind"] = self.row["kind"] = "SENSITIVE"
        for status, state in (("terminal", "terminal"), ("decision", None), ("captured", None), (None, None)):
            with self.subTest(status=status), patch.dict(self.row, owner_status=status):
                self.assertEqual((self.read() or {}).get("state"), state)

    def test_live_owner_status_settles_a_stale_hold(self):
        self.cache["hold"] = "policy"
        self.assertIsNone(self.read())
        self.row.update(hold=None, owner_status="decision")
        self.assertEqual(self.read()["thread"], POLICY)
        self.row["owner_status"] = "held"
        self.assertIsNone(self.read())
        self.assertEqual(probe.job_row(self.row, "live")["hold"], "On hold")
        self.row["hold"] = "Policy review"
        self.assertEqual(probe.job_row(self.row, "live")["hold"], "Policy review")

    def test_owner_status_is_a_live_closed_value(self):
        self.assertIsNone(probe.job_row(self.row, "live")["ownerStatus"])
        for value, shown in (("captured", "captured"), (None, None), ("private text", "checking"), (["bad"], "checking")):
            with self.subTest(value=value), patch.dict(self.row, owner_status=value):
                self.assertEqual(probe.job_row(self.row, "live")["ownerStatus"], shown)
                self.assertIsNone(probe.job_row(self.row, "loading")["ownerStatus"])

    def test_malformed_records_do_not_break_other_jobs(self):
        for field in ("kind", "decision", "answered", "resolve", "escalated_at", "pushed_head"):
            with self.subTest(field=field), patch.dict(self.cache, {field: ["bad"]}):
                self.assertIsNone(self.read())


if __name__ == "__main__":
    unittest.main()
