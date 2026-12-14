"""Exercise the probe exec path with an isolated PTY and a synthetic Herdr."""
import base64
import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shlex
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import threading
import time


def read_until(fd, expected):
    deadline = time.monotonic() + 6
    data = b""
    while expected not in data and time.monotonic() < deadline:
        if not select.select([fd], [], [], max(0, deadline - time.monotonic()))[0]:
            break
        try:
            chunk = os.read(fd, 4096)
        except OSError as error:
            if error.errno != errno.EIO:
                raise
            break
        if not chunk:
            break
        data += chunk
    assert expected in data, "Missing synthetic PTY response"


def run_pty(command, disconnect):
    pid, fd = pty.fork()
    if pid == 0:
        os.execv(command[0], command)
    try:
        read_until(fd, b"SAMPLE READY")
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 37, 101, 0, 0))
        os.write(fd, b"sample task\n")
        read_until(fd, b"RECEIVED sample task (37, 101)")
        if not disconnect:
            os.write(fd, b"\x02q")
            read_until(fd, b"DETACHED")
        else:
            os.close(fd)
            fd = None
        for _ in range(100):
            ended, status = os.waitpid(pid, os.WNOHANG)
            if ended:
                pid = None
                assert os.WIFEXITED(status) and os.WEXITSTATUS(status) == 0, status
                return
            time.sleep(0.03)
        raise AssertionError("Attach client did not exit")
    finally:
        if fd is not None:
            os.close(fd)
        if pid is not None:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)


def swift_terminal(root, proof, command, listener=None, server=None):
    checks = 20 if listener else 1
    with subprocess.Popen([".build/terminal-tests", proof, str(checks), *command],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as client:
        try:
            if listener:
                for _ in range(checks):
                    with listener.accept()[0] as connection:
                        with subprocess.Popen(server, stdin=connection, stdout=connection,
                                              stderr=subprocess.DEVNULL) as peer:
                            try:
                                assert select.select([client.stdout], [], [], 15)[0], "Missing drop request"
                                assert client.stdout.readline() == b"disconnect\n", "SwiftTerm did not confirm input"
                                connection.shutdown(socket.SHUT_RDWR)
                                peer.wait(timeout=10)
                            finally:
                                if peer.poll() is None:
                                    peer.terminate()
            out, errors = client.communicate(timeout=20)
            assert b"CANARY" not in out + errors and b"SAMPLE-TASK" not in out + errors
            assert client.returncode == 0, "SwiftTerm verification failed"
        finally:
            if client.poll() is None:
                client.kill()
    for file in root.rglob("*"):
        if file.is_file() and file.name not in ("herdr", "reader.py"):
            assert b"OUT-CANARY" not in file.read_bytes() and b"SAMPLE-TASK" not in file.read_bytes()


def over_ssh(root, remote, proof):
    user_key, host_key = (root / name for name in ("client_key", "host_key"))
    for key in (user_key, host_key):
        subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
    known_hosts = root / "known_hosts"
    known_hosts.write_text("sample-test " + host_key.with_suffix(".pub").read_text())
    conf = root / "sshd_config"
    conf.write_text(f"HostKey {host_key}\n"
                    f"AuthorizedKeysFile {user_key.with_suffix('.pub')}\n"
                    "StrictModes no\nUsePAM no\nPasswordAuthentication no\n"
                    "KbdInteractiveAuthentication no\nDisableForwarding yes\n")
    server_log = root / "sshd.log"
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(8)

        server = ["/usr/sbin/sshd", "-i", "-f", str(conf), "-E", str(server_log)]

        def serve():
            with listener.accept()[0] as connection:
                subprocess.run(server, stdin=connection, stdout=connection, stderr=subprocess.DEVNULL, timeout=12)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        command = ["/usr/bin/ssh", "-F", "/dev/null", "-tt", "-e", "none", "-x", "-a",
                   "-p", str(listener.getsockname()[1]), "-o", f"UserKnownHostsFile={known_hosts}",
                   "-o", "HostKeyAlias=sample-test", "-o", "StrictHostKeyChecking=yes",
                   "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-i", str(user_key), "127.0.0.1", remote]
        try:
            run_pty(command, disconnect=False)
        except AssertionError as error:
            if server_log.exists():
                raise AssertionError(server_log.read_text()) from error
            raise
        finally:
            thread.join(timeout=13)
        if "--swift" in sys.argv:
            swift_terminal(root, proof, command, listener, server)


def main():
    source = Path("Sources/probe.py").read_text()
    agent = dict(name="sample", workspace_id="wA", pane_id="wA:p1", terminal_id="term_123abc",
                 agent="codex", agent_status="idle", agent_session={"kind": "codex", "value": "sample"})
    with tempfile.TemporaryDirectory(prefix="factory-pty-") as folder:
        root = Path(folder)
        # Replace the reader's environment after loading it but before invoking any action.
        code = source.split('if __name__ == "__main__":', 1)[0] + """
ROOT = Path(%r)
HERDR = %r
hostname = lambda: "Sample's Mac"
if sys.argv[1:] == ["proof"]:
    print(inventory({})[0]["proof"])
else:
    os.write(1, b"PREAMBLE\\r\\n")
    attach(*sys.argv[1:])
""" % (str(root), str(root / "herdr"))
        reader = root / "reader.py"
        reader.write_text(code)
        fake = root / "herdr"
        fixture = """#!/usr/bin/python3
import json, os, signal, sys, tty
args = sys.argv[1:]
if args == ["agent", "list"]:
    print(json.dumps({"result": {"agents": [%r]}}))
elif args == ["agent", "get", "wA:p1"]:
    print(json.dumps({"result": {"agent": %r}}))
elif args == ["workspace", "list"]:
    print(json.dumps({"result": {"workspaces": [{"workspace_id": "wA", "label": "Sample"}]}}))
elif args == ["terminal", "attach", "term_123abc"]:
    assert all(os.isatty(fd) for fd in range(3))
    signal.signal(signal.SIGHUP, lambda *_: sys.exit(0))
    tty.setraw(0)
    os.write(1, b"SAMPLE READY\\r\\n\\x1b]777;notify;OUT-CANARY;OUT-CANARY\\x07")
    line = bytearray()
    while not line.endswith(b"\\n"):
        line.extend(os.read(0, 1))
    rows, cols = os.get_terminal_size().lines, os.get_terminal_size().columns
    if line.startswith(b"trial-"):
        expected = b"SAMPLE-TASK-1234" * 6400
        received = bytearray()
        while len(received) < len(expected):
            block = os.read(0, min(8192, len(expected) - len(received)))
            if not block:
                sys.exit(2)
            received.extend(block)
        if received != expected or (rows, cols) != (37, 101):
            sys.exit(3)
        os.write(1, b"VERIFIED " + line.strip()[6:] + b" END\\r\\n")
    else:
        os.write(1, b"RECEIVED " + line.strip() + b" (" + str(rows).encode() + b", " + str(cols).encode() + b")\\r\\n")
    escaped = os.read(0, 1) + os.read(0, 1)
    assert escaped == b"\\x02q"
    os.write(1, b"DETACHED\\r\\n")
else:
    sys.exit(1)
""" % (agent, agent)
        fake.write_text(fixture)
        fake.chmod(0o700)
        python = ["/usr/bin/python3", "-ISB"]
        proof = subprocess.check_output(python + [str(reader), "proof"], text=True).strip()
        target = ["Sample's Mac", "wA:p1", proof]
        run_pty(python + [str(reader)] + target, disconnect=False)
        encoded = base64.b64encode(code.encode()).decode()
        bootstrap = 'import base64; exec(compile(base64.b64decode("%s"), "probe.py", "exec"))' % encoded
        remote = shlex.join(python + ["-c", bootstrap] + target)
        run_pty(["/bin/sh", "-c", "exec " + remote], disconnect=True)
        if "--swift" in sys.argv:
            swift_terminal(root, proof, python + [str(reader)] + target)
            print("SwiftTerm passed: verified startup, 100 KiB input, resize, private output and detach")
        if "--ssh" in sys.argv:
            over_ssh(root, remote, proof)
            print("OpenSSH PTY passed against a disposable loopback sshd")
            if "--swift" in sys.argv:
                print("SwiftTerm passed 20 forced SSH drops with fresh explicit connections")
    print("PTY passed: live input/output, resize, explicit detach, and SSH-style command/disconnect")


if __name__ == "__main__":
    main()
