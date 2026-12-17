"""Private read-only monitor. Only the Swift child knows how to reach a Mac."""
import argparse
from http.cookies import SimpleCookie, CookieError
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
from pathlib import Path
import re
import secrets
import subprocess
import threading
import time


ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "Web" / "dist"


class Feed:
    """Share the latest projection across all tabs without queuing old readings."""
    def __init__(self):
        self.changed = threading.Condition()
        self.latest = None
        self.updated = 0

    def read(self, pipe):
        for line in pipe:
            with self.changed:
                self.latest = line.rstrip(b"\n")
                self.updated = time.monotonic()
                self.changed.notify_all()


class Server(ThreadingHTTPServer):
    def __init__(self, port, *, demo=False, host=None, user=None, serve_identity=False):
        if serve_identity and (not host or not user or demo):
            raise ValueError("Serve identity requires a live host and a user")
        self.serve_identity = serve_identity
        self.demo, self.user = demo, user
        self.key = secrets.token_urlsafe(18)
        self.session = secrets.token_urlsafe(32)
        self.feed = Feed()
        self.slots = threading.BoundedSemaphore(32)
        self.files = {"/": DIST / "index.html"}
        for path in DIST.rglob("*"):
            if path.is_file() and not path.is_symlink():
                self.files["/" + path.relative_to(DIST).as_posix()] = path
        super().__init__(("127.0.0.1", port), Handler)
        self.host = host or "127.0.0.1:%d" % self.server_port
        self.origin = ("https://" if host else "http://") + self.host

    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        super().process_request(request, address)

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.slots.release()


class Handler(BaseHTTPRequestHandler):
    timeout = 12

    def log_message(self, *args):
        pass  # Never log request paths, credentials or data.

    def trusted(self):
        if self.headers.get_all("Host") != [self.server.host]:
            return False
        if self.server.user and self.headers.get_all("Tailscale-User-Login") != [self.server.user]:
            return False
        # Links from a message can navigate to the empty shell. Origin and site
        # checks still apply to the stream, credentials and other resources.
        if self.command == "GET" and self.path == "/" and self.headers.get("Sec-Fetch-Mode") == "navigate":
            return True
        if self.headers.get("Sec-Fetch-Site") not in (None, "none", "same-origin"):
            return False
        origins = self.headers.get_all("Origin")
        return origins == [self.server.origin] or (not origins and self.command == "GET")

    def authenticated(self):
        # trusted() already checked the exact Tailscale Serve login and Host.
        if self.server.demo or self.server.serve_identity:
            return True
        cookie = SimpleCookie()
        try:
            cookie.load(self.headers.get("Cookie", ""))
        except CookieError:
            return False
        value = cookie.get("factory_session")
        return bool(value and value.value.isascii() and
                    secrets.compare_digest(value.value, self.server.session))

    def reply(self, status, data=b"", mime="text/plain", cookie=None):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; object-src 'none'; base-uri 'none'; "
                         "frame-ancestors 'none'; form-action 'self'")
        if cookie:
            self.send_header("Set-Cookie", cookie)
        if data is not None:
            self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if data:
            self.wfile.write(data)

    def do_POST(self):
        if not self.trusted() or self.server.demo or self.server.serve_identity:
            return self.reply(403)
        if self.path != "/api/session":
            return self.reply(404)
        if self.headers.get("Content-Type") != "text/plain" or self.headers.get("Transfer-Encoding"):
            return self.reply(400)
        if self.headers.get_all("Content-Length") != [str(len(self.server.key))]:
            return self.reply(401)
        if not secrets.compare_digest(self.rfile.read(len(self.server.key)), self.server.key.encode()):
            return self.reply(401)
        cookie = "factory_session=%s; Path=/; HttpOnly; SameSite=Strict; Max-Age=604800" % self.server.session
        if self.server.user:
            cookie += "; Secure"
        self.reply(204, cookie=cookie)

    def do_GET(self):
        if not self.trusted():
            return self.reply(403)
        if self.path in self.server.files:
            path = self.server.files[self.path]
            mime = {".webmanifest": "application/manifest+json", ".js": "text/javascript"}.get(
                path.suffix, mimetypes.guess_type(path.name)[0] or "application/octet-stream")
            return self.reply(200, path.read_bytes(), mime)
        if self.path == "/api/session":
            return self.reply(200, json.dumps({"allowed": self.authenticated()}).encode(), "application/json")
        if self.path != "/api/events":
            return self.reply(404)
        if not self.authenticated():
            return self.reply(401)
        self.reply(200, None, "text/event-stream")
        feed = self.server.feed
        last = 0
        try:
            while True:
                with feed.changed:
                    if not feed.changed.wait_for(lambda: feed.updated != last, timeout=15):
                        return  # A stalled monitor must never look connected.
                    last, data = feed.updated, feed.latest
                if time.monotonic() - last >= 15:
                    return
                self.wfile.write(b"data: " + data + b"\n\n")
        except OSError:
            pass  # Closed browser or write deadline.


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--demo", action="store_true", help="Only synthetic data on loopback")
    mode.add_argument("--live", action="store_true", help="Poll this Mac and configured SSH targets")
    parser.add_argument("--mac", action="append", default=[], help="Trusted SSH alias (repeatable)")
    parser.add_argument("--port", type=int, default=9475)
    parser.add_argument("--host", help="Exact HTTPS hostname of this Mac on Serve, including any nondefault port")
    parser.add_argument("--serve-identity", action="store_true",
                        help="Trust Tailscale Serve identity on a dedicated, trusted Mac without an extra key")
    parser.add_argument("--user", help="Exact Tailscale login allowed to connect")
    args = parser.parse_args()
    if args.demo and (args.mac or args.host or args.user or args.serve_identity):
        parser.error("Demo is local only and has no SSH targets")
    if (args.host is not None or args.user is not None or args.serve_identity) and not (
            args.host and re.fullmatch(r"[a-z0-9-]+\.[a-z0-9-]+\.ts\.net(?::[1-9][0-9]{0,4})?", args.host)
            and (":" not in args.host or int(args.host.split(":")[1]) <= 65535)
            and args.user and re.fullmatch(r"[!-~]+", args.user)):
        parser.error("Supply both a Tailscale hostname and a login")
    if not (DIST / "index.html").is_file() or not (ROOT / ".build/web-monitor").is_file():
        parser.error("Run Web/build.sh first")
    with Server(args.port, demo=args.demo, host=args.host, user=args.user,
                serve_identity=args.serve_identity) as http:
        if not args.demo and not args.serve_identity:
            try:
                with open("/dev/tty", "w") as tty:
                    print("Monitor access key (changes on restart):", http.key, file=tty)
            except OSError:
                parser.error("Start live mode in a private terminal for the access key")
        command = [".build/web-monitor"] + (["--demo"] if args.demo else args.mac)
        with subprocess.Popen(command, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as child:
            try:
                threading.Thread(target=http.feed.read, args=(child.stdout,), daemon=True).start()
                print("SWE Factory", http.origin, flush=True)
                http.timeout = 1
                while child.poll() is None:
                    http.handle_request()
                raise SystemExit("Monitor stopped. Check the SSH targets and build.")
            except KeyboardInterrupt:
                pass
            finally:
                child.terminate()


if __name__ == "__main__":
    main()
