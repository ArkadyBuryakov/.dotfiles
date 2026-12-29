#!/usr/bin/env python3
"""Markdown/PlantUML preview server: owns one project and its window (started by cli.py).

  server.py <root>        serve a project
  server.py --pick <dir>  let the user pick one in the window, browsing from <dir>

It lives as long as its window. Editors (nvim: nvim/lua/mdpreview) connect to a unix socket, any
number of them, and exchange one JSON object per line:
  in:  {"cmd": "open", "path", "content"?} add/activate a tab and focus the window
       {"cmd": "update", "path", "content"}, {"cmd": "detach", "path"}
       {"cmd": "edit_failed", "path", "msg"} when the editor refused an edit
       {"cmd": "focus"}, {"cmd": "quit"}
  out: {"event": "opened", "path", "attached"} a tab exists; sent for all of them on connect
       {"event": "closed", "path"} a tab was closed in the UI
       {"event": "edit", "path", "start", "old", "new"} edit from the page for an attached buffer
Sending a path's content attaches it: the tab shows the editor's buffer, and that editor gets the
edits made in the page. The last editor to send a path has it. Other tabs, also those of an editor
that has disconnected, follow the file on disk and are edited there.
The page gets state over SSE (/events). All paths are real paths.
"""
import fcntl
import hashlib
import heapq
import json
import mimetypes
import os
import queue
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

sys.dont_write_bytecode = True
from common import HERE, RUN, connect_or_start, resolve, run_path, send  # noqa: E402

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "mdpreview")
VENDOR = {
    "markdown-it.min.js": "https://cdn.jsdelivr.net/npm/markdown-it@14.1.0/dist/markdown-it.min.js",
    "mermaid.min.js": "https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js",
    "highlight.min.js": "https://cdn.jsdelivr.net/gh/highlightjs/cdn-release@11.10.0/build/highlight.min.js",
    "highlight-github.min.css": "https://cdn.jsdelivr.net/gh/highlightjs/cdn-release@11.10.0/build/styles/github.min.css",
    "github-markdown-light.css": "https://cdn.jsdelivr.net/npm/github-markdown-css@5.8.1/github-markdown-light.css",
}
RECENT = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")), "mdpreview", "recent.json")
RECENT_PROJECTS, RECENT_FILES = 15, 10  # how many are kept
MD_EXT = (".md", ".markdown")
PUML_EXT = (".puml", ".plantuml", ".pu", ".iuml", ".wsd")
POLL_SECONDS = 0.5
# Not searched for the file tree: dependencies and caches, whose READMEs would bury the project's own.
SKIP_DIRS = {".git", ".hg", ".svn", "node_modules", "bower_components", "venv", ".venv", "site-packages", "__pycache__",
             ".cache", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".idea", ".obsidian", ".next", ".nuxt",
             ".terraform", ".direnv", ".cargo", ".rustup", ".npm", ".bun", ".gradle", ".m2", "target"}
TREE_SECONDS, TREE_FILES = 10, 20000  # limits of one search
INDEX_SECONDS, SEARCH_RESULTS = 60, 200  # limits of the picker's search

lock = threading.RLock()
tabs = {}  # path -> {"content", "owner", "mtime", "version"}; owner: the editor connection it is attached to
order = []  # paths in tab order
active = None
clients = []  # one queue per SSE connection
editors = []  # connected editor sockets
root = None  # the project; None while picking one
pick_dir = None  # where picking starts
project_lock = None  # open file whose lock makes this the only server of the project
browser = None
browser_started = 0
port = None
stopping = threading.Lock()
vendor_lock = threading.Lock()
puml_slots = threading.Semaphore(2)


def emit(obj, to=None):
    """Send to one editor, or to all of them."""
    with lock:
        for sock in [to] if to else list(editors):
            try:
                send(sock, obj)
            except OSError:
                pass  # its reader thread cleans up


def kind(path):
    return "plantuml" if path.lower().endswith(PUML_EXT) else "markdown"


def tab_json(path):
    t = tabs[path]
    return {"path": path, "kind": kind(path), "content": t["content"], "version": t["version"], "attached": t["owner"] is not None}


def broadcast(msg):
    with lock:
        for q in clients:
            q.put(msg)


def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path


def state_msg():
    title = "preview · " + tilde(root) if root else "preview"
    return {"type": "state", "title": title, "root": root, "pickDir": pick_dir, "order": list(order), "active": active}


def read_file(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read(), os.stat(path).st_mtime
    except OSError:
        return None, None


def set_content(path, content, owner):
    t = tabs[path]
    changed = content is not None and content != t["content"]
    attached_changed = (owner is None) != (t["owner"] is None)
    t["owner"] = owner
    if changed:
        t["content"] = content
        t["version"] += 1
    if changed or attached_changed:
        broadcast({"type": "tab", "tab": tab_json(path)})


def open_tab(path, content=None, owner=None):
    """Add or activate a tab. Without content it keeps its editor, or else shows the file."""
    global active
    path = os.path.realpath(path)
    with lock:
        mtime = None
        if content is None and not (path in tabs and tabs[path]["owner"]):
            content, mtime = read_file(path)
            if content is None:
                broadcast({"type": "toast", "text": f"Cannot read {path}"})
                return
        if path not in tabs:
            tabs[path] = {"content": content, "owner": owner, "mtime": mtime, "version": 1}
            order.append(path)
            broadcast({"type": "tab", "tab": tab_json(path)})
        elif content is not None:
            tabs[path]["mtime"] = mtime
            set_content(path, content, owner)
        active = path
        broadcast(state_msg())
        emit({"event": "opened", "path": path, "attached": tabs[path]["owner"] is not None})
    remember(path, root)


def detach(path):
    content, tabs[path]["mtime"] = read_file(path)
    set_content(path, content, None)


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
        if tabs[path]["owner"]:
            emit({"event": "edit", "path": path, "start": start, "old": old, "new": new}, tabs[path]["owner"])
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
        set_content(path, content, None)


def handle_command(msg, editor):
    cmd, path = msg.get("cmd"), msg.get("path")
    if cmd == "open":
        open_tab(path, msg.get("content"), editor if msg.get("content") is not None else None)
        focus_window()
    elif cmd == "update":
        with lock:
            if path in tabs:
                set_content(path, msg.get("content"), editor)
    elif cmd == "detach":
        with lock:
            if path in tabs and tabs[path]["owner"] is editor:
                detach(path)
    elif cmd == "edit_failed":
        edit_failed(path, msg.get("msg", "edit failed"))
    elif cmd == "focus":
        focus_window()
    elif cmd == "quit":
        shutdown()


def serve_editor(sock):
    with lock:
        editors.append(sock)
        for p in order:
            emit({"event": "opened", "path": p, "attached": tabs[p]["owner"] is not None}, sock)
    try:
        for line in sock.makefile("rb"):
            try:
                handle_command(json.loads(line), sock)
            except Exception as e:  # one bad message must not cost the connection
                print(f"mdpreview: {e!r}", file=sys.stderr, flush=True)
    except OSError:
        pass
    with lock:
        editors.remove(sock)
        for p, t in tabs.items():
            if t["owner"] is sock:
                detach(p)
    sock.close()


def accept_editors(listener):
    while True:
        sock, _ = listener.accept()
        threading.Thread(target=serve_editor, args=(sock,), daemon=True).start()


def claim_project(path):
    """Become the server of a project; False if there is one already."""
    global root, project_lock
    f = open(run_path(path, ".lock"), "w")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        f.close()
        return False
    project_lock, root = f, path
    address = run_path(path, ".sock")
    if os.path.exists(address):
        os.unlink(address)  # left by a crash
    listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    listener.bind(address)
    listener.listen()
    threading.Thread(target=accept_editors, args=(listener,), daemon=True).start()
    remember(path)
    return True


def recent():
    """What was opened last, newest first: {"path", "root"}, root being the project a file was opened in, None for projects.

    In the file projects are plain strings and files are objects."""
    try:
        with open(RECENT, encoding="utf-8") as f:
            items = json.load(f)
    except (OSError, ValueError):
        return []
    found = []
    for item in items if isinstance(items, list) else []:
        path, project = (item.get("path"), item.get("root")) if isinstance(item, dict) else (item, None)
        if isinstance(path, str) and (os.path.isfile(path) if isinstance(project, str) else os.path.isdir(path)):
            found.append({"path": path, "root": project})
    return found


def save_recent(items):
    kept, left = [], {True: RECENT_FILES, False: RECENT_PROJECTS}  # limited apart, or files would push out the projects
    for item in items:
        is_file = item["root"] is not None
        if left[is_file]:
            left[is_file] -= 1
            kept.append(item if is_file else item["path"])
    try:
        os.makedirs(os.path.dirname(RECENT), exist_ok=True)
        part = f"{RECENT}.{os.getpid()}"
        with open(part, "w", encoding="utf-8") as f:
            json.dump(kept, f, indent=1)
        os.replace(part, RECENT)
    except OSError as e:
        print(f"mdpreview: {e}", file=sys.stderr, flush=True)


def remember(path, project=None):
    save_recent([{"path": path, "root": project}, *(r for r in recent() if r["path"] != path)])


def pick(target, project=None):
    """The user picked a file or project: take it on in this window, or go to the window that has it."""
    path, file = resolve(target, project if project and os.path.isdir(project) else None)
    with lock:
        if root:
            return
        ours = claim_project(path)
        if ours:
            if file:
                open_tab(file)
            else:
                broadcast(state_msg())
    if not ours:
        with connect_or_start(path) as sock:
            send(sock, {"cmd": "open", "path": file} if file else {"cmd": "focus"})
        threading.Thread(target=shutdown).start()


def previewable(name):
    return name.lower().endswith(MD_EXT + PUML_EXT)


def browse(path):
    """What the picker lists for a directory."""
    path = os.path.realpath(os.path.expanduser(path))
    dirs, files = [], []
    with os.scandir(path) as it:
        for e in it:
            if e.is_dir():
                dirs.append({"name": e.name, "path": e.path, "dir": True, "project": os.path.exists(os.path.join(e.path, ".git"))})
            elif previewable(e.name):
                files.append({"name": e.name, "path": e.path, "dir": False})
    for entries in dirs, files:
        entries.sort(key=lambda e: (e["name"].startswith("."), e["name"].lower()))
    return {"dir": path, "label": tilde(path), "parent": os.path.dirname(path), "entries": dirs + files,
            "recent": [{"name": os.path.basename(r["path"]) or r["path"], "label": tilde(os.path.dirname(r["path"]) if r["root"] else r["path"]),
                        "dir": not r["root"], "project": not r["root"], **r} for r in recent()]}


class Index:
    """Every directory and previewable file below a directory, collected in the background for the picker's search.

    Goes level by level, so what is near is found first, and leaves hidden directories for last."""

    def __init__(self, top):
        self.top = top
        self.entries = []  # (path relative to top, "repo" | "folder" | "file")
        self.done = self.truncated = False

    def collect(self):
        todo, hidden = deque([""]), deque()
        deadline = time.monotonic() + INDEX_SECONDS
        while (todo or hidden) and index is self and not root:
            if time.monotonic() > deadline:
                self.truncated = True
                break
            rel = (todo or hidden).popleft()
            dirs, files, kind = [], [], "folder"
            try:
                with os.scandir(os.path.join(self.top, rel)) as it:
                    for e in it:
                        if e.name == ".git":
                            kind = "repo"
                        elif e.is_dir(follow_symlinks=False):
                            if e.name not in SKIP_DIRS:
                                dirs.append(e.name)
                        elif previewable(e.name):
                            files.append(e.name)
            except OSError:
                continue  # not readable, or gone
            if rel:
                self.entries.append((rel, kind))
            self.entries += [(os.path.join(rel, f), "file") for f in files]
            for d in dirs:
                (hidden if d.startswith(".") else todo).append(os.path.join(rel, d))
        self.done = True

    def search(self, query):
        """The best matches: all words are in the path, at least one of them in the name."""
        query = query.lower()
        words = query.split()
        hits = []
        for rel, kind in self.entries[:]:
            low = rel.lower()
            if not all(w in low for w in words):
                continue
            name = low.rsplit("/", 1)[-1]
            if not any(w in name for w in words):
                continue
            if query in (name, os.path.splitext(name)[0]):
                rank = 0
            elif name.startswith(query):
                rank = 1
            else:
                rank = 2 if all(w in name for w in words) else 3
            hits.append((rank, kind != "repo", rel.count("/"), low, rel, kind))
        return [{"name": os.path.basename(rel), "label": os.path.dirname(rel), "path": os.path.join(self.top, rel),
                 "dir": kind != "file", "project": kind == "repo"} for *_, rel, kind in heapq.nsmallest(SEARCH_RESULTS, hits)], len(hits)


index = None  # the Index of the directory shown in the picker


def search(path, query):
    """Without a query this only starts the index, so that it is ready by the time one is typed."""
    global index
    with lock:
        if not index or index.top != path:
            index = Index(path)  # an earlier one stops when it sees that it was replaced
            threading.Thread(target=index.collect, daemon=True).start()
        current = index
    done, truncated = current.done, current.truncated  # before the search, so "done" means nothing was missed
    results, total = current.search(query) if query.strip() else ([], 0)
    return {"results": results, "total": total, "done": done, "truncated": truncated}


def tree():
    """All previewable files of the project, relative to its root."""
    found, truncated = [], False
    deadline = time.monotonic() + TREE_SECONDS
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if x not in SKIP_DIRS]
        found += [os.path.relpath(os.path.join(d, f), root) for f in files if previewable(f)]
        if len(found) > TREE_FILES or time.monotonic() > deadline:
            truncated = True
            break
    return {"files": sorted(found), "truncated": truncated}


def profile_dir():
    return os.path.join(RUN, f"profile-{os.getpid()}")


def open_window():
    """The window has a browser process of its own; the server goes when that does."""
    global browser, browser_started
    browser_started = time.monotonic()
    browser = subprocess.Popen(
        ["chromium", f"--app=http://127.0.0.1:{port}/", "--user-data-dir=" + profile_dir(), "--class=mdpreview",
         "--no-first-run", "--no-default-browser-check", "--disable-extensions", "--disable-sync"],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def focus_window():
    if browser and time.monotonic() - browser_started > 2:  # a new window gets the focus by itself
        subprocess.Popen([os.path.join(HERE, "focus.sh"), str(browser.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def shutdown():
    if not stopping.acquire(blocking=False):
        return
    if root:
        try:
            os.unlink(run_path(root, ".sock"))
        except OSError:
            pass
    for sock in list(editors):  # they start a new server when they next open something
        try:
            sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
    if browser:
        browser.terminate()
        try:
            browser.wait(5)
        except subprocess.TimeoutExpired:
            browser.kill()
    if project_lock:
        project_lock.close()  # the project can be opened again from here on
    for _ in range(6):  # helper processes of the browser may write there for a moment more
        shutil.rmtree(profile_dir(), ignore_errors=True)
        time.sleep(0.5)
    os._exit(0)


def poll_files():
    while True:
        time.sleep(POLL_SECONDS)
        with lock:
            for path, t in tabs.items():
                if t["owner"]:
                    continue
                try:
                    mtime = os.stat(path).st_mtime
                except OSError:
                    continue
                if mtime != t["mtime"]:
                    content, t["mtime"] = read_file(path)
                    set_content(path, content, None)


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
        roots = [os.path.dirname(p) for p in tabs] + ([root] if root else [])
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

    def reply_json(self, obj):
        self.reply(200, json.dumps(obj).encode(), "application/json")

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
        elif url.path == "/api/tree" and root:
            self.reply_json(tree())
        elif url.path == "/api/browse":
            try:
                self.reply_json(browse(parse_qs(url.query).get("dir", ["~"])[0]))
            except OSError as e:
                self.reply(400, (e.strerror or str(e)).encode())
        elif url.path == "/api/search" and not root:
            args = parse_qs(url.query)
            self.reply_json(search(args.get("dir", ["/"])[0], args.get("q", [""])[0]))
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
            if previewable(target) and os.path.isfile(target):
                open_tab(target)
            else:
                subprocess.Popen(["xdg-open", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        elif path == "/api/pick":
            if not os.path.exists(msg.get("path", "")):
                return self.reply(400, b"it no longer exists")
            pick(msg["path"], msg.get("root"))
        elif path == "/api/forget":
            save_recent([r for r in recent() if r["path"] != msg.get("path")])
        else:
            return self.reply(404)
        self.reply(204)


def main():
    global pick_dir, port
    if sys.argv[1] == "--pick":
        pick_dir = sys.argv[2]
    elif not claim_project(sys.argv[1]):
        return
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    srv.daemon_threads = True
    port = srv.server_port
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: threading.Thread(target=shutdown).start())
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    threading.Thread(target=poll_files, daemon=True).start()
    open_window()
    while browser.poll() is None:
        time.sleep(0.1)
    shutdown()
    threading.Event().wait()  # another thread is shutting down and ends the process


if __name__ == "__main__":
    main()
