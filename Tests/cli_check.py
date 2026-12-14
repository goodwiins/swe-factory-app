"""Run Herdr 0.9.1 against a disposable socket, never an interactive session."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading


def check(probe):
    if not probe.HERDR or subprocess.check_output([probe.HERDR, "--version"]).strip() != b"herdr 0.9.1":
        print("Skipped CLI transport test (requires Herdr 0.9.1)")
        return
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        os.environ.clear()
        os.environ.update(HOME=tmp, PATH="/usr/bin:/bin", HERDR_SOCKET_PATH=tmp + "/test.sock",
                          HERDR_CONFIG_PATH=tmp + "/config.toml")
        probe.ROOT = Path(tmp) / "factory"
        (probe.ROOT / "repos").mkdir(parents=True)
        (probe.ROOT / "repos/demo.json").write_text(json.dumps({"name": "demo", "path": str(probe.ROOT)}))
        with socket.socket(socket.AF_UNIX) as server:
            server.bind(os.environ["HERDR_SOCKET_PATH"])
            server.listen()
            server.settimeout(0.25)
            done = threading.Event()
            thread = threading.Thread(target=respond, args=(server, done), daemon=True)
            thread.start()
            try:
                assert probe.inventory({}) == []
                for runtime in ("claude", "codex"):
                    reply = probe.start(runtime, "demo", "123456abcdef", host=probe.hostname(), initial="--literal test")
                    assert "sent its initial task" in reply["message"]
                    retry = probe.start(runtime, "demo", "123456abcdef", host=probe.hostname(), initial="--literal test")
                    assert retry.get("confirmedLaunch") == "123456abcdef"
                    assert "No task sent on retry" in retry["message"]
                    agent = probe.inventory({})[-1]
                    assert agent["kind"] == runtime
                    host = probe.hostname()
                    probe.focus(host, agent["id"], agent["proof"])
                    reply = probe.control("interrupt", host, agent["id"], agent["proof"], "working", "", "")
                    assert reply["message"].startswith("Escape sent")
                    reply = probe.control("rename", host, agent["id"], agent["proof"], "idle", "", "sample-review")
                    assert reply["message"] == "Agent renamed in Herdr."
                print("Herdr CLI passed with simulated workspaces, runtimes, prompt, interrupt and rename")
            finally:
                done.set()
                thread.join(timeout=1)


def respond(server, done):
    agents, spaces = [], []
    while not done.is_set():
        try:
            stream, _ = server.accept()
        except socket.timeout:
            continue
        with stream:
            req = json.loads(stream.makefile().readline())
            method, params = req["method"], req.get("params") or {}
            if method == "ping":
                value = dict(type="pong", version="0.9.1", protocol=22,
                             capabilities=dict(live_handoff=True, detached_server_daemon=True))
            elif method == "workspace.list":
                value = dict(type="workspace_list", workspaces=spaces)
            elif method == "agent.list":
                value = dict(type="agent_list", agents=agents)
            elif method == "workspace.create":
                assert params["cwd"] == str((Path.home() / "factory").resolve())
                wid = "w" + str(len(spaces) + 1)
                workspace = dict(workspace_id=wid, label=params["label"])
                spaces.append(workspace)
                pane = dict(pane_id=wid + ":p1", terminal_id="term_" + format(len(spaces), "x"), workspace_id=wid)
                value = dict(type="workspace_created", workspace=workspace, root_pane=pane, tab={})
            elif method == "pane.get":
                value = dict(type="pane_info", pane=pane)
            elif method == "agent.start":
                agent = dict(**pane, name=params["name"], agent=params["kind"], agent_status="idle",
                             interactive_ready=True)
                agents.append(agent)
                value = dict(type="agent_started", agent=agent, argv=[agent["agent"]])
            elif method in ("agent.focus", "agent.get"):
                value = dict(type="agent_info", agent=agent)
            elif method == "agent.prompt":
                assert params["target"] == agent["pane_id"] and params["text"] == "--literal test"
                agent["agent_status"] = "working"
                value = dict(type="agent_info", agent=agent)
            elif method == "agent.send_keys":
                assert params["target"] == agent["pane_id"] and params["keys"] == ["esc"]
                agent["agent_status"] = "idle"
                value = dict(type="agent_info", agent=agent)
            elif method == "agent.rename":
                assert params["target"] == agent["pane_id"] and params["name"] == "sample-review"
                agent["name"] = params["name"]
                value = dict(type="agent_info", agent=agent)
            else:
                raise AssertionError(method)
            stream.sendall(json.dumps(dict(id=req["id"], result=value)).encode() + b"\n")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
    import probe
    check(probe)
