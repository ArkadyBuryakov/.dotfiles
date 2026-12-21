#!/usr/bin/env python3
"""Markdown/PlantUML preview server for one nvim session (see init.lua).

nvim talks to it over stdin/stdout, one JSON object per line:
  in:  {"cmd": "open"|"update"|"detach", "path": ..., "content": ...}
       {"cmd": "edit_failed", "path": ..., "msg": ...} when nvim refused an edit
  out: {"port": N} once listening, {"event": "closed", "path": ...} when a tab is closed in the UI
       {"event": "edit", "path", "start", "old", "new"} edit from the page for an attached buffer
The page gets state over SSE (/events). Tabs whose nvim buffer is gone follow the file on disk,
and edits made in the page to such tabs are written to the file directly.
The server exits when stdin closes, i.e. when nvim exits.
"""
import hashlib
import json
import mimetypes
import os
import queue
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "mdpreview")
VENDOR = {
    "markdown-it.min.js": "https://cdn.jsdelivr.net/npm/markdown-it@14.1.0/dist/markdown-it.min.js",
    "mermaid.min.js": "https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js",
    "highlight.min.js": "https://cdn.jsdelivr.net/gh/highlightjs/cdn-release@11.10.0/build/highlight.min.js",
    "highlight-github.min.css": "https://cdn.jsdelivr.net/gh/highlightjs/cdn-release@11.10.0/build/styles/github.min.css",
    "github-markdown-light.css": "https://cdn.jsdelivr.net/npm/github-markdown-css@5.8.1/github-markdown-light.css",
}
PUML_EXT = (".puml", ".plantuml", ".pu", ".iuml", ".wsd")
POLL_SECONDS = 0.5

lock = threading.RLock()
tabs = {}  # path -> {"content", "attached", "mtime", "version"}
order = []  # paths in tab order
active = None
clients = []  # one queue per SSE connection
title = sys.argv[1] if len(sys.argv) > 1 else "preview"
vendor_lock = threading.Lock()
puml_slots = threading.Semaphore(2)


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def kind(path):
    return "plantuml" if path.lower().endswith(PUML_EXT) else "markdown"


def tab_json(path):
    t = tabs[path]
    return {"path": path, "kind": kind(path), "content": t["content"], "version": t["version"], "attached": t["attached"]}


def broadcast(msg):
    with lock:
        for q in clients:
            q.put(msg)


def state_msg():
    return {"type": "state", "title": title, "order": list(order), "active": active}


def read_file(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read(), os.stat(path).st_mtime
    except OSError:
        return None, None


def set_content(path, content, attached):
    t = tabs[path]
    t["attached"] = attached
    if content is not None and content != t["content"]:
        t["content"] = content
        t["version"] += 1
        broadcast({"type": "tab", "tab": tab_json(path)})


def open_tab(path, content=None, attached=False, activate=True):
    global active
    path = os.path.abspath(path)
    with lock:
        if content is None:
            content, mtime = read_file(path)
            if content is None:
                return False
        else:
            mtime = None
        if path not in tabs:
            tabs[path] = {"content": content, "attached": attached, "mtime": mtime, "version": 1}
            order.append(path)
            broadcast({"type": "tab", "tab": tab_json(path)})
        else:
            set_content(path, content, attached)
        if activate:
            active = path
        broadcast(state_msg())
    return True


def close_tab(path):
    global active
    with lock:
        if path not in tabs:
            return
        i = order.index(path)
        order.remove(path)
        del tabs[path]
        if active == path:
            active = order[min(i, len(order) - 1)] if order else None
        broadcast(state_msg())
    emit({"event": "closed", "path": path})


def edit_failed(path, why):
    with lock:
        broadcast({"type": "toast", "text": f"{os.path.basename(path)}: {why}"})
        if path in tabs:
            broadcast({"type": "tab", "tab": tab_json(path)})  # undo the page's optimistic render


def locate(lines, start, old):
    """Index where `old` sits in `lines`: at `start` if it still does, else its only other match."""
    n = len(old)
    if n and lines[start:start + n] == old:
        return start
    hits = [i for i in range(len(lines) - n + 1) if n and lines[i:i + n] == old]
    return hits[0] if len(hits) == 1 else None


def edit(msg):
    """Replace lines `old` (expected at 0-based `start`) with `new`, in the nvim buffer or the file."""
    path, start, old, new = msg.get("path"), msg.get("start"), msg.get("old"), msg.get("new")
    if not (isinstance(start, int) and isinstance(old, list) and isinstance(new, list)
            and all(isinstance(x, str) for x in old + new)):
        return
    with lock:
        if path not in tabs:
            return
        if tabs[path]["attached"]:
            emit({"event": "edit", "path": path, "start": start, "old": old, "new": new})
            return
        try:
            with open(path, encoding="utf-8") as f:
                lines = f.read().split("\n")
            at = locate(lines, start, old)
            if at is None:
                return edit_failed(path, "the file changed; edit not applied")
            lines[at:at + len(old)] = new
            content = "\n".join(lines)
            with open(path, "w", encoding="utf-8") as f:
                f.write(content)
            tabs[path]["mtime"] = os.stat(path).st_mtime
        except (OSError, UnicodeDecodeError) as e:
            return edit_failed(path, str(e))
        set_content(path, content, False)


def handle_command(msg):
    cmd, path = msg.get("cmd"), msg.get("path")
    if cmd == "open":
        open_tab(path, msg.get("content"), attached=msg.get("content") is not None)
    elif cmd == "update":
        with lock:
            if path in tabs:
                set_content(path, msg.get("content"), True)
    elif cmd == "detach":
        with lock:
            if path in tabs:
                tabs[path]["attached"] = False
                content, mtime = read_file(path)
                tabs[path]["mtime"] = mtime
                set_content(path, content, False)
    elif cmd == "edit_failed":
        edit_failed(path, msg.get("msg", "edit failed"))


def poll_files():
    while True:
        time.sleep(POLL_SECONDS)
        with lock:
            for path, t in tabs.items():
                if t["attached"]:
                    continue
                try:
                    mtime = os.stat(path).st_mtime
                except OSError:
                    continue
                if mtime != t["mtime"]:
                    content, t["mtime"] = read_file(path)
                    set_content(path, content, False)


def vendor_file(name):
    os.makedirs(CACHE, exist_ok=True)
    dest = os.path.join(CACHE, name)
    with vendor_lock:
        if not os.path.exists(dest):
            with urllib.request.urlopen(VENDOR[name], timeout=30) as r:
                data = r.read()
            with open(dest + ".part", "wb") as f:
                f.write(data)
            os.replace(dest + ".part", dest)
    return dest


def render_plantuml(src):
    key = hashlib.sha256(src.encode()).hexdigest()
    dest = os.path.join(CACHE, "puml", key + ".svg")
    if os.path.exists(dest):
        with open(dest, "rb") as f:
            return f.read(), True
    if "@start" not in src:
        src = "@startuml\n" + src + "\n@enduml\n"
    with puml_slots:
        p = subprocess.run(["plantuml", "-tsvg", "-pipe", "-charset", "UTF-8"], input=src.encode(), capture_output=True, timeout=60)
    ok = p.returncode == 0 and p.stdout.lstrip().startswith(b"<")
    if ok:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(p.stdout)
        return p.stdout, True
    # On syntax errors plantuml still draws an error image; pass it on, but don't cache it.
    return (p.stdout if p.stdout.lstrip().startswith(b"<") else p.stderr), False


def allowed_file(path):
    path = os.path.realpath(path)
    home = os.path.realpath(os.path.expanduser("~"))
    with lock:
        roots = [os.path.dirname(p) for p in tabs]
    return any(path.startswith(r.rstrip("/") + "/") for r in roots + [home])


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):  # noqa: A002 - silence request logging
        pass

    def host_ok(self):
        # Blocks DNS rebinding: only accept requests addressed to our own loopback address.
        # POSTs must also come from our own page (browsers always send Origin on POST), so other
        # sites can't write files or run xdg-open through us.
        me = f"127.0.0.1:{self.server.server_address[1]}"
        if self.headers.get("Host") == me and (self.command != "POST" or self.headers.get("Origin") == "http://" + me):
            return True
        self.send_error(403)
        return False

    def reply(self, code, body=b"", ctype="text/plain; charset=utf-8", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length", 0)))

    def do_GET(self):
        if not self.host_ok():
            return
        url = urlparse(self.path)
        if url.path == "/":
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                self.reply(200, f.read(), "text/html; charset=utf-8")
        elif url.path.startswith("/vendor/"):
            name = url.path[len("/vendor/"):]
            if name not in VENDOR:
                return self.reply(404)
            try:
                with open(vendor_file(name), "rb") as f:
                    self.reply(200, f.read(), mimetypes.guess_type(name)[0] or "application/octet-stream")
            except Exception as e:
                self.reply(502, f"cannot fetch {name}: {e}".encode())
        elif url.path.startswith("/fs/"):
            path = unquote(url.path[len("/fs"):])
            if not (allowed_file(path) and os.path.isfile(path)):
                return self.reply(404)
            with open(path, "rb") as f:
                self.reply(200, f.read(), mimetypes.guess_type(path)[0] or "application/octet-stream")
        elif url.path == "/events":
            self.events()
        else:
            self.reply(404)

    def events(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        q = queue.Queue()
        with lock:
            for p in order:
                q.put({"type": "tab", "tab": tab_json(p)})
            q.put(state_msg())
            clients.append(q)
        try:
            while True:
                try:
                    msg = q.get(timeout=15)
                    data = "data: " + json.dumps(msg) + "\n\n"
                except queue.Empty:
                    data = ": ping\n\n"
                self.wfile.write(data.encode())
                self.wfile.flush()
        except OSError:
            pass
        finally:
            with lock:
                clients.remove(q)
        self.close_connection = True

    def do_POST(self):
        global active
        if not self.host_ok():
            return
        path = urlparse(self.path).path
        if path == "/api/plantuml":
            svg, ok = render_plantuml(self.body().decode("utf-8", "replace"))
            ctype = "image/svg+xml" if svg.lstrip().startswith(b"<") else "text/plain; charset=utf-8"
            return self.reply(200, svg, ctype, {"X-Puml-Ok": "1" if ok else "0"})
        msg = json.loads(self.body() or b"{}")
        if path == "/api/activate":
            with lock:
                if msg.get("path") in tabs:
                    active = msg["path"]
                    broadcast(state_msg())
        elif path == "/api/edit":
            edit(msg)
        elif path == "/api/close":
            close_tab(msg.get("path"))
        elif path == "/api/open":
            target = msg.get("target", "")
            if target.endswith((".md", ".markdown") + PUML_EXT) and os.path.isfile(target):
                open_tab(target)
            else:
                subprocess.Popen(["xdg-open", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        else:
            return self.reply(404)
        self.reply(204)


def main():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    srv.daemon_threads = True
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    threading.Thread(target=poll_files, daemon=True).start()
    emit({"port": srv.server_port})
    for line in sys.stdin:
        line = line.strip()
        if line:
            try:
                handle_command(json.loads(line))
            except Exception as e:
                print(f"mdpreview: {e}", file=sys.stderr)
    broadcast({"type": "quit"})
    time.sleep(0.2)


if __name__ == "__main__":
    main()
