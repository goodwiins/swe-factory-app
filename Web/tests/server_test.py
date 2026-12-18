"""Run after Web/build.sh. Only use synthetic snapshots and loopback HTTP."""
import http.client
import io
import json
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import threading
import unittest

WEB = Path(__file__).resolve().parents[1]
BUILD = WEB.parent / ".build"
sys.path.insert(0, str(WEB))
from server import Server


class HttpTests(unittest.TestCase):
    def setUp(self):
        self.server = Server(0, host="mini.example.ts.net", user="owner@example.org")
        self.server.feed.read(io.BytesIO(b'{"demo":false}\n'))
        thread = threading.Thread(target=self.server.serve_forever, args=(0.02,))
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(self.server.shutdown)
        self.headers = {"Host": self.server.host, "Tailscale-User-Login": self.server.user,
                        "Origin": self.server.origin, "Content-Type": "text/plain"}

    def request(self, path, data=None, **headers):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=2)
        self.addCleanup(conn.close)
        conn.request("POST" if data is not None else "GET", path, data, dict(self.headers, **headers))
        reply = conn.getresponse()
        self.addCleanup(reply.close)
        self.assertEqual(reply.getheader("Cache-Control"), "no-store")
        return reply

    def test_only_authenticated_events(self):
        self.assertEqual(self.request("/api/events").status, 401)
        self.assertEqual(self.request("/api/session", "z" * 24).status, 401)
        result = self.request("/api/session", self.server.key)
        self.assertEqual(result.status, 204)
        cookie = result.getheader("Set-Cookie")
        for attr in ("HttpOnly", "SameSite=Strict", "Secure"):
            self.assertIn(attr, cookie)
        cookie = cookie.split(";")[0]
        self.assertNotIn(self.server.key, cookie)
        stream = self.request("/api/events", Cookie=cookie)
        self.assertEqual(stream.getheader("Content-Type"), "text/event-stream")
        self.assertEqual(stream.readline(), b'data: {"demo":false}\n')
        self.assertEqual(self.request("/api/events", Cookie=cookie, Host="untrusted").status, 403)
        self.assertEqual(self.request("/api/events", Cookie=cookie,
                                      **{"Tailscale-User-Login": "other@example.org"}).status, 403)

    def test_serve_identity_on_separate_https_port(self):
        for kwargs in [{}, dict(host="mini.example.ts.net"), dict(user="owner"),
                       dict(host="mini.example.ts.net", user="owner", demo=True)]:
            with self.assertRaises(ValueError):
                Server(0, serve_identity=True, **kwargs)
        self.server.serve_identity = True
        self.server.host += ":8443"
        self.server.origin += ":8443"
        self.assertEqual(self.request("/api/events").status, 403)
        self.headers.update(Host=self.server.host, Origin=self.server.origin)
        self.assertEqual(self.request("/api/events").status, 200)
        self.assertEqual(self.request("/api/session", self.server.key).status, 403)
        self.assertEqual(self.request("/api/events", Origin="https://mini.example.ts.net").status, 403)
        nav = {"Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "navigate"}
        self.assertEqual(self.request("/", **nav).status, 200)
        self.assertEqual(self.request("/api/events", **nav).status, 403)
        del self.headers["Tailscale-User-Login"]
        self.assertEqual(self.request("/api/events").status, 403)
        self.assertEqual(self.request("/", **nav).status, 403)
        self.assertEqual(self.request("/api/events", **{"Tailscale-User-Login": "other@example.org"}).status, 403)

    def test_origin_and_route_limits(self):
        self.assertEqual(self.request("/api/session", self.server.key, Origin="https://other").status, 403)
        self.assertEqual(self.request("/api/session", self.server.key,
                                      **{"Sec-Fetch-Site": "cross-site"}).status, 403)
        self.assertEqual(self.request("/api/session", self.server.key,
                                      **{"Content-Type": "application/json"}).status, 400)
        for route in ("/api/jobs", "/api/terminal", "/api/events?mac=other", "/../server.py",
                      "/api/events/../session", "/.build/web-example.json"):
            self.assertEqual(self.request(route).status, 404)
        self.assertEqual(self.request("/api/answer", "test").status, 404)


class ProjectionTests(unittest.TestCase):
    def monitor(self, folder, *args):
        proc = subprocess.Popen([str(BUILD / "web-monitor"), *args], cwd=folder, stdout=subprocess.PIPE)
        self.addCleanup(proc.stdout.close)
        self.addCleanup(proc.wait, 3)
        self.addCleanup(proc.terminate)
        return proc

    def frame(self, proc):
        self.assertTrue(select.select([proc.stdout], [], [], 15)[0], "missing monitor heartbeat")
        return json.loads(proc.stdout.readline())

    def test_same_job_on_two_hosts(self):
        with tempfile.TemporaryDirectory() as folder:
            mini, book = json.loads((BUILD / "web-example.json").read_text())
            shared = mini["jobs"][0]
            shared["identity"] = "shared-identity"
            book["jobs"].append(shared)
            mini["jobs"].append(dict(shared, id="../bad", identity="not-a-job"))
            agent = mini["agents"].pop(0)
            book["agents"].append(agent)
            path = Path(folder) / ".build" / "web-example.json"
            path.parent.mkdir()
            path.write_text(json.dumps([mini, book]))
            proc = self.monitor(folder, "--demo")
            frame = self.frame(proc)
            self.assertEqual(len(frame["jobs"]), 8)
            ticket = next(j for j in frame["jobs"] if j["id"] == shared["id"])
            self.assertEqual(ticket["workers"], ["2"])
            self.assertEqual(ticket["lane"], "Working now")
            for value in ("private-test-proof", "shared-identity", "../bad", "w428:p1", "b"*64, "ownerDecision"):
                self.assertNotIn(value, json.dumps(frame))

            for worker in frame["agents"]:
                self.assertTrue({"workspace", "proof", "id", "controlReady"}.isdisjoint(worker))

    def test_decision_privacy_and_suppression(self):
        with tempfile.TemporaryDirectory() as folder:
            mini, book = json.loads((BUILD / "web-example.json").read_text())
            job = next(j for j in book["jobs"] if j["issue"] == "DEV-425")
            route = dict(job["ownerDecision"], text="private decision", answer="private reply")
            job["ownerDecision"] = dict(route, state="recorded")
            book["jobs"].append(dict(job, id="sensitive", escalation="SENSITIVE",
                                     ownerDecision=dict(route, state="terminal")))
            book["jobs"].append(dict(job, id="invalid-thread", ownerDecision=dict(route, thread="wrong")))
            path = Path(folder) / ".build" / "web-example.json"
            path.parent.mkdir()
            path.write_text(json.dumps([mini, book]))
            frame = self.frame(self.monitor(folder, "--demo"))
            needs = [j for j in frame["jobs"] if j["lane"] == "Needs you"]
            self.assertEqual([j["id"] for j in needs], ["sensitive"])
            self.assertIn("own terminal", needs[0]["decisionGuide"])
            recorded = next(j for j in frame["jobs"] if j["id"] == job["id"])
            self.assertIn("Answer recorded", recorded["reasons"])
            for value in ("private decision", "private reply", "questionURL", route["thread"], route["key"]):
                self.assertNotIn(value, json.dumps(frame))

    def test_lost_reader_keeps_stale_rows(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "Sources" / "probe.py"
            path.parent.mkdir()
            data = json.loads((BUILD / "web-example.json").read_text())[0]
            path.write_text("import sys\nassert sys.argv[1:] == ['snapshot']\nprint(%r)" % json.dumps(data))
            proc = self.monitor(folder)
            self.assertEqual(self.frame(proc)["hosts"][0]["state"], "connecting")
            first = self.frame(proc)
            self.assertEqual(first["hosts"][0]["state"], "online")
            path.unlink()
            for _ in range(8):
                last = self.frame(proc)
                if last["hosts"][0]["state"] == "offline":
                    break
            self.assertEqual(last["hosts"][0]["state"], "offline")
            self.assertEqual(first["hosts"][0]["seen"], last["hosts"][0]["seen"])
            self.assertEqual(last["agents"], first["agents"])
            self.assertEqual(len(last["jobs"]), len(first["jobs"]))
            self.assertTrue(all(not j["live"] and j["lane"] == "Unconfirmed" for j in last["jobs"]))


if __name__ == "__main__":
    unittest.main()
