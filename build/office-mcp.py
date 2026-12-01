#!/usr/bin/env python3
"""office-mcp.py — the Writer agent session (`OfficeApp --agent`) as an MCP server, so Claude Code can call its ops as tools.

MCP over stdio (JSON-RPC 2.0, one message per line), no packages beyond the standard library. The server starts one
`OfficeApp --agent [file]` and keeps it for its whole life, so every tool call edits the same document. The tools are made
from `OfficeApp --agent --ops-json`, the same op table `--agent --help` prints, so the two never list different ops.
No logic lives here: a tool call is sent as one request line and the reply line comes back as the tool's result. The one
addition is that PNGs a reply names (`render`'s files, `uishot`'s out) also come back as image content, so the caller
sees the pages.

    python3 build/office-mcp.py [--app PATH] [file.docx]
    python3 build/office-mcp.py [--app PATH] [--kind writer|sheets|slides] --socket PATH      # drive the OPEN window instead

With --socket the server connects to the window's agent endpoint (the status bar's "Let an agent control this window"
switch; the path is shown in its tooltip) and edits the user's own document; --app is still used for the op list.

PATH defaults to $OFFICE_APP, then .build-shared/release/OfficeApp beside this script's repo. Registering it with
Claude Code: build/office-mcp.md.
"""

import base64
import json
import os
import re
import subprocess
import sys

PROTOCOL = "2025-06-18"


def log(*a):
    print("office-mcp:", *a, file=sys.stderr, flush=True)


def default_app():
    if os.environ.get("OFFICE_APP"):
        return os.environ["OFFICE_APP"]
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(repo, ".build-shared", "release", "OfficeApp")


def top_level_split(text, seps):
    """Split on any of `seps` outside brackets: "nodes:[{id, x}], links?" -> ["nodes:[{id, x}]", " links?"]."""
    parts, depth, cur = [], 0, ""
    for ch in text:
        if ch in "[{(":
            depth += 1
        elif ch in "]})":
            depth -= 1
        if depth == 0 and ch in seps:
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    parts.append(cur)
    return [p.strip() for p in parts if p.strip()]


KINDS = {".xlsx": "sheets", ".pptx": "slides", ".docx": "writer"}


def kind_flags(kind):
    return ["--" + kind] if kind else []


def schema(args, cursor_ops=True):
    """The input schema for an op from its args string ("dir, pages?, scale?", "at | from+to", "series:[{name, values}]").
    A name followed by "?" is optional, and so is every name in a list of alternatives ("a | b"). Types are left to the
    session, which checks them and names the problem in its error reply."""
    props, required = {}, []
    alternatives = len(top_level_split(args, "|")) > 1
    for token in top_level_split(args, ",|"):
        for piece in token.split("+") if re.fullmatch(r"[\w+?]+", token) else [token]:
            m = re.match(r"(\w+)(\?)?", piece)
            if not m:
                continue
            name = m.group(1)
            props.setdefault(name, {"description": piece})
            if not m.group(2) and not alternatives and not token.endswith("?") and name not in required:
                required.append(name)
    # Every op places the cursor first (AgentSession.placeCursor): at, or from + to.
    cursor = "where the op works: a paragraph id, \"start\", \"end\", or {\"para\": id, \"offset\": n}; from + to select a range"
    for name in (("at", "from", "to") if cursor_ops else ()):
        props[name] = {"description": cursor}
    out = {"type": "object", "properties": props, "additionalProperties": True}
    if required:
        out["required"] = required
    return out


class Session:
    def __init__(self, app, file, kind=None):
        self.cmd = [app, "--agent"] + kind_flags(kind) + ([file] if file else [])
        self.proc = None
        self.next_id = 0

    def start(self):
        if self.proc and self.proc.poll() is None:
            return
        log("starting", " ".join(self.cmd))
        self.proc = subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=sys.stderr,
                                     text=True, bufsize=1)

    def call(self, request):
        self.start()
        self.next_id += 1
        request = dict(request, id=self.next_id)
        self.proc.stdin.write(json.dumps(request) + "\n")
        self.proc.stdin.flush()
        while True:
            line = self.proc.stdout.readline()
            if not line:
                self.proc = None
                return {"ok": False, "error": "the agent session ended (the next call starts a new one, with a new document)"}
            try:
                reply = json.loads(line)
            except ValueError:
                log("not a reply:", line.rstrip()[:200])
                continue
            if isinstance(reply, dict) and reply.get("id") == self.next_id:
                return reply


def ops_table(app, kind=None):
    out = subprocess.run([app, "--agent"] + kind_flags(kind) + ["--ops-json"], capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def images(reply):
    """PNG files a reply names: render's "files", uishot's "out"."""
    paths = list(reply.get("files") or [])
    if isinstance(reply.get("out"), str):
        paths.append(reply["out"])
    content = []
    for p in paths:
        if isinstance(p, str) and p.lower().endswith(".png") and os.path.isfile(p):
            with open(p, "rb") as f:
                content.append({"type": "image", "data": base64.b64encode(f.read()).decode(), "mimeType": "image/png"})
    return content


class SocketSession(Session):
    """The same request/reply lines, over the open window's Unix socket instead of a child process."""

    def __init__(self, path):
        self.path = path
        self.sock = None
        self.next_id = 0

    def call(self, request):
        import socket
        if self.sock is None:
            try:
                self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.sock.connect(self.path)
                self.rfile = self.sock.makefile("r", encoding="utf-8")
            except OSError as e:
                self.sock = None
                return {"ok": False, "error": f"cannot reach the window's agent endpoint at {self.path}: {e} (is the switch on?)"}
        self.next_id += 1
        request = dict(request, id=self.next_id)
        try:
            self.sock.sendall((json.dumps(request) + "\n").encode())
            while True:
                line = self.rfile.readline()
                if not line:
                    raise OSError("closed")
                try:
                    reply = json.loads(line)
                except ValueError:
                    continue
                if isinstance(reply, dict) and reply.get("id") == self.next_id:
                    return reply
        except OSError:
            self.sock = None
            return {"ok": False, "error": "the window closed the agent endpoint (the next call reconnects if it is switched on again)"}


def main():
    argv = sys.argv[1:]
    app = default_app()
    sock = None
    kind = None
    while argv[:1] in (["--app"], ["--socket"], ["--kind"]):
        if argv[0] == "--app":
            app = argv[1]
        elif argv[0] == "--kind":
            kind = argv[1]
        else:
            sock = argv[1]
        argv = argv[2:]
    file = argv[0] if argv else None
    if not kind and file:
        kind = KINDS.get(os.path.splitext(file)[1].lower())
    if kind not in (None, "writer", "sheets", "slides"):
        sys.exit("office-mcp: --kind is writer, sheets or slides")
    if kind == "writer":
        kind = None
    ops = ops_table(app, kind)
    names = {op["name"] for op in ops}
    tools = [{"name": op["name"],
              "description": op["summary"] + (" (an edit: one undo step)" if op["edits"] else "")
              + (f". Arguments: {op['args']}" if op["args"] else ""),
              "inputSchema": schema(op["args"], kind is None)} for op in ops]
    session = SocketSession(sock) if sock else Session(app, file, kind)

    def respond(mid, result=None, error=None):
        msg = {"jsonrpc": "2.0", "id": mid}
        if error:
            msg["error"] = error
        else:
            msg["result"] = result
        sys.stdout.write(json.dumps(msg) + "\n")
        sys.stdout.flush()

    for line in sys.stdin:
        if not line.strip():
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            respond(None, error={"code": -32700, "message": "parse error"})
            continue
        method, mid, params = msg.get("method"), msg.get("id"), msg.get("params") or {}
        if mid is None:
            continue  # a notification (initialized, cancelled): nothing to answer
        if method == "initialize":
            respond(mid, {"protocolVersion": params.get("protocolVersion", PROTOCOL),
                          "capabilities": {"tools": {}},
                          "serverInfo": {"name": "starling-office", "version": "1"},
                          "instructions": ("Spreadsheet" if kind == "sheets" else "Presentation" if kind == "slides" else "Writer")
                                          + " agent session: every tool edits or reads one open document. "
                                          "Ops are the ribbon's own commands; render returns the pages as images."})
        elif method == "ping":
            respond(mid, {})
        elif method == "tools/list":
            respond(mid, {"tools": tools})
        elif method == "tools/call":
            name = params.get("name")
            if name not in names:
                respond(mid, error={"code": -32602, "message": f"unknown tool {name}"})
                continue
            args = dict(params.get("arguments") or {})
            args.pop("id", None)
            reply = session.call(dict(args, op=name))
            content = [{"type": "text", "text": json.dumps(reply)}]
            if reply.get("ok"):
                content += images(reply)
            respond(mid, {"content": content, "isError": not reply.get("ok", False)})
        else:
            respond(mid, error={"code": -32601, "message": f"no method {method}"})


if __name__ == "__main__":
    main()
