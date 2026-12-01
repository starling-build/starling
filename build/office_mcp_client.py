"""office_mcp_client.py — a minimal MCP client for build/office-mcp.py, the way an outside agent talks to it.

It starts the server over stdio, does the MCP handshake (initialize, initialized, tools/list), then calls tools by name.
A tool's reply is the session's JSON reply; a reply with ok false raises AgentError naming the op and its arguments.
Used by scripts that author documents through the agent (build/office-suite-docx.py).
"""

import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


class AgentError(Exception):
    pass


class OfficeMCP:
    def __init__(self, app=None, file=None, log=None):
        cmd = [sys.executable, os.path.join(HERE, "office-mcp.py")]
        if app:
            cmd += ["--app", app]
        if file:
            cmd.append(file)
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log or sys.stderr,
                                     text=True, bufsize=1)
        self.next_id = 0
        self.calls = 0
        init = self.rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                       "clientInfo": {"name": "office-mcp-client", "version": "1"}})
        self.instructions = init.get("instructions", "")
        self.notify("notifications/initialized")
        self.tools = {t["name"]: t for t in self.rpc("tools/list")["tools"]}

    def notify(self, method, params=None):
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": method, "params": params or {}}) + "\n")
        self.proc.stdin.flush()

    def rpc(self, method, params=None):
        self.next_id += 1
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.next_id, "method": method,
                                          "params": params or {}}) + "\n")
        self.proc.stdin.flush()
        while True:
            line = self.proc.stdout.readline()
            if not line:
                raise AgentError(f"the server ended during {method}")
            msg = json.loads(line)
            if msg.get("id") != self.next_id:
                continue
            if "error" in msg:
                raise AgentError(f"{method}: {msg['error']}")
            return msg["result"]

    def call(self, tool, **args):
        """Calls a tool; returns the session's reply (a dict). Images in the result are dropped: the files are on disk."""
        if tool not in self.tools:
            raise AgentError(f"no tool {tool}")
        self.calls += 1
        result = self.rpc("tools/call", {"name": tool, "arguments": args})
        reply = json.loads(result["content"][0]["text"])
        if result.get("isError") or not reply.get("ok"):
            raise AgentError(f"{tool}({json.dumps(args)[:300]}): {reply.get('error')}")
        return reply

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=30)
        except Exception:
            self.proc.kill()
