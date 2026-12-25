"""Exercise a sibling one-reply engine with synthetic jobs and a fake Linear store."""
import importlib.machinery
import importlib.util
import os
from pathlib import Path
import sys
import tempfile
from unittest.mock import Mock, patch


def check(engine, home):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
    sys.path.insert(0, str(engine / "ui"))
    import probe
    from factory_ui import links, sources
    from factory_ui.readers import live

    loader = importlib.machinery.SourceFileLoader("fixture", str(engine / "payload/factory/bin/factory"))
    factory = importlib.util.module_from_spec(importlib.util.spec_from_loader("fixture", loader))
    loader.exec_module(factory)
    factory.JOBS = probe.ROOT / "jobs"
    assert home in factory.JOBS.parents
    factory.STORE = Mock(spec=["viewer_id", "post_comment"])
    factory.STORE.viewer_id.return_value = "owner"
    factory.answer_repo = Mock(return_value="example/demo")
    factory.save = factory.write_local

    for phase, kind in (("escalated", "POLICY"), ("pr-open", "DEFECT")):
        job = "example-" + kind.lower()
        question = "Which result?"
        d = dict(id=job, repo="demo", phase=phase, linear="DEV-34", home="studio",
                 round=3, pr=42, pushed_head="a"*40, decision=dict(kind=kind, verdict="ESCALATE"),
                 asked_q=factory.chat_qhash(question))
        asked = "2026-12-16T15:00:00Z"
        if phase == "escalated":
            d.update(escalated_at=asked, kind=kind)
        else:
            d.update(asked_at=asked)
        factory.write_local(d)
        (factory.JOBS / job / "decision.md").write_text(
            f"ESCALATE\nKIND: {kind}\n## For the human\n{question}\n\n## Private\nOther details\n")

        def read():
            listed = factory.list_row(d, None)
            if hasattr(factory, "owner_status"):  # engine 0.2.173 and later
                listed["owner_status"] = factory.owner_status(d)
            rows = live.parse_list({"jobs": [listed]})["rows"]
            merged = sources.jobs_rows(probe.ROOT, live_rows=rows)
            row = links.add(next(row for row in merged if row["id"] == job))
            return probe.job_row(row, "live")["ownerDecision"]

        assert read() is None
        thread = factory.post_question(d)
        route = read()
        assert route and route["state"] == "reply" and route["thread"] == thread, route
        # A posted thread can outlive the matching ask in the shared record.
        recorded = d.pop("asked_q")
        factory.write_local(d)
        assert read() is None
        d["asked_q"] = factory.chat_qhash("A different question?")
        factory.write_local(d)
        assert read() is None
        d["asked_q"] = recorded
        factory.write_local(d)
        assert read() == route
        root = dict(id=thread, user="owner", body=factory.question_body(d), createdAt="2026-12-16T15:01:00Z")
        reply = dict(id="example-reply", user="owner", body="Use the second result.", createdAt="2026-12-16T15:02:00Z")
        assert not factory.owner_replies(d, factory.epoch(asked), [], [root, reply])[0]
        reply["parentId"] = thread
        answers, parent = factory.owner_replies(d, factory.epoch(asked), [], [root, reply])
        assert len(answers) == 1 and parent == thread
        factory.record_answered(d, answers, "sample", factory.answer_scope(d), parent)
        assert factory.current_answer(d) and read()["state"] == "recorded"
        d["answered"]["deferred"] = "missing"
        factory.write_local(d)
        assert read()["state"] == "checking"
        d["answered"]["deferred"] = True
        factory.write_local(d)
        assert read()["state"] == "followUp"
        d["pushed_head"] = "b"*40
        factory.write_local(d)
        assert factory.question_id(d) != thread and read() is None
        replacement = factory.post_question(d)
        assert read()["thread"] == replacement
        # Reusing the answer from the original revision is not allowed.
        assert not factory.owner_replies(d, factory.epoch(asked), [], [root, reply])[0]
        for seconds, source in ((60, "Claude Code"), (120, "Codex")):
            dialog = dict(source=source + " (from chat)", t=answers[0]["t"] + seconds)
            if source == "Codex":
                dialog["dialog_id"] = "local-owner-dialog"
            factory.record_answered(d, [dialog], "dialog", factory.answer_scope(d), replacement)
            assert d["answered"]["at"] == factory.answer_time(dialog["t"])
            assert d["answered"].get("dialog_id") == dialog.get("dialog_id")
            assert d["answered"]["local_chat"] and read()["state"] == "recorded"
        d.update(phase="review")
        factory.write_local(d)
        assert read() is None
    print("One reply passed for POLICY and DEFECT using the engine writer, dashboard and app reader")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Pass the path to a trusted SWE Factory checkout with one-reply support.")
    with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, HOME=tmp, FACTORY_HOST="studio",
                                                         PATH="/usr/bin:/bin", clear=True):
        check(Path(sys.argv[1]).resolve(), Path(tmp))
