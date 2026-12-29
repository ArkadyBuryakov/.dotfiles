"""Shared by cli.py and server.py: how an instance is found, started and talked to.

There is one server (and one window) per project root. It listens on a unix socket named after
the root; see server.py for the messages."""
import hashlib
import json
import os
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))
RUN = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/tmp/mdpreview-{os.getuid()}", "mdpreview")
START_TIMEOUT = 10


def run_path(root, ext):
    os.makedirs(RUN, mode=0o700, exist_ok=True)
    return os.path.join(RUN, hashlib.sha256(root.encode()).hexdigest()[:16] + ext)


def project_root(path):
    """The git repository around a file, or else its directory."""
    start = d = os.path.dirname(path)
    while True:
        if os.path.exists(os.path.join(d, ".git")):
            return d
        if d == os.path.dirname(d):
            return start
        d = os.path.dirname(d)


def resolve(target, root=None):
    """(root, file or None) for a file or directory to open."""
    target = os.path.realpath(target)
    if os.path.isdir(target):
        return target, None
    return os.path.realpath(root) if root else project_root(target), target


def start_server(args):
    """Runs a server in a session of its own, so it outlives whoever started it."""
    os.makedirs(RUN, mode=0o700, exist_ok=True)
    with open(os.path.join(RUN, "log"), "ab") as log:
        return subprocess.Popen([sys.executable, os.path.join(HERE, "server.py"), *args], cwd="/",
                                stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)


def connect(root):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(run_path(root, ".sock"))
        return s
    except OSError:
        s.close()
        return None


def connect_or_start(root):
    proc = None
    deadline = time.monotonic() + START_TIMEOUT
    while time.monotonic() < deadline:
        s = connect(root)
        if s:
            return s
        # A server exits at once if another one still has the project (starting or shutting down)
        if proc is None or proc.poll() is not None:
            proc = start_server([root])
        time.sleep(0.05)
    raise TimeoutError(f"the preview server did not start, see {RUN}/log")


def send(sock, msg):
    sock.sendall(json.dumps(msg).encode() + b"\n")
