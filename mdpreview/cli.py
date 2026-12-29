#!/usr/bin/env python3
"""Markdown/PlantUML previewer: one window per project, one tab per file.

  mdpreview                      pick a project or a file in the window
  mdpreview <dir>                open a project
  mdpreview <file> [--root DIR]  open a file; its project is DIR, or the git repository around it,
                                 or its directory
  mdpreview --attach DIR         for editors: open project DIR and relay its messages (JSON lines,
                                 see server.py) over stdin/stdout
"""
import argparse
import os
import shutil
import sys
import threading

sys.dont_write_bytecode = True
from common import connect_or_start, resolve, send, start_server  # noqa: E402

PICK_DIRS = [os.path.expanduser("~/Projects"), os.path.expanduser("~"), "/"]  # where picking starts: the first that exists


def attach(root):
    sock = connect_or_start(os.path.realpath(root))

    def from_server():
        while data := sock.recv(65536):
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
        os._exit(0)  # the window was closed

    threading.Thread(target=from_server, daemon=True).start()
    for line in sys.stdin.buffer:
        sock.sendall(line)
    os._exit(0)  # the editor is gone; the server notices the closed connection


def main():
    p = argparse.ArgumentParser(prog="mdpreview", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("target", nargs="?", help="file or directory")
    p.add_argument("--root", metavar="DIR", help="project of the file")
    p.add_argument("--attach", metavar="DIR", help=argparse.SUPPRESS)
    args = p.parse_args()
    if not shutil.which("chromium"):
        p.exit(1, "mdpreview: chromium is not installed\n")
    try:
        if args.attach:
            attach(args.attach)
        elif args.target:
            if not os.path.exists(args.target):
                p.exit(1, f"mdpreview: no such file or directory: {args.target}\n")
            root, file = resolve(args.target, args.root)
            with connect_or_start(root) as sock:
                send(sock, {"cmd": "open", "path": file} if file else {"cmd": "focus"})
        else:
            start_server(["--pick", next(d for d in PICK_DIRS if os.path.isdir(d))])
    except (OSError, TimeoutError) as e:
        p.exit(1, f"mdpreview: {e}\n")


if __name__ == "__main__":
    main()
