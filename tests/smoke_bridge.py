"""Smoke test: bridge/t3lab_sketchup_bridge.py against the real extension server on a fake SketchUp API (Ruby).

    python -I tests/smoke_bridge.py        (needs ruby on PATH)

1. SketchUp down: initialize / ping work, tools/list falls back to the snapshot, a call returns sketchup_not_running.
2. Server up: live tools/list, get_status, an error result, the activity log, the fair queue (a call that cannot start
   in time comes back sketchup_busy), --tier=read hides and refuses changes, the command line, the Agent Bar --dump.
3. Wire protocol 1 and review before apply: the bridge sends the extension's auth token; dry_run -> preview_token through
   the bridge; and the bridge guard: an extension without the "dry_run" capability (a fake 1.0.0 on port 49922) never
   receives dry_run / preview_token.
Ports 49920-49922 and a temporary APPDATA.
"""

import json
import os
import socket
import socketserver
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BRIDGE = os.path.join(ROOT, "bridge", "t3lab_sketchup_bridge.py")
BAR = os.path.join(ROOT, "bridge", "t3lab_agent_bar.py")
FAKE = os.path.join(ROOT, "tests", "run_fake_server.rb")
PORT = 49921
failed = []


def check(label, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  -> " + str(detail)[:400]))
    if not ok:
        failed.append(label)


class Client:
    def __init__(self, env, *args):
        self.proc = subprocess.Popen([sys.executable, "-I", BRIDGE] + list(args), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, env=env)
        self.n = 0
        self.lock = threading.Lock()

    def request(self, method, params=None):
        with self.lock:
            self.n += 1
            my = self.n
            msg = {"jsonrpc": "2.0", "id": my, "method": method}
            if params is not None:
                msg["params"] = params
            self.proc.stdin.write((json.dumps(msg) + "\n").encode())
            self.proc.stdin.flush()
            while True:
                reply = json.loads(self.proc.stdout.readline())
                if reply.get("id") == my:
                    return reply

    def init(self, name="claude-ai"):
        r = self.request("initialize", {"protocolVersion": "2025-06-18", "clientInfo": {"name": name, "version": "1"}})
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()
        return r

    def call(self, name, args=None):
        return self.request("tools/call", {"name": name, "arguments": args or {}})["result"]

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(10)


def text(result):
    return result["content"][0]["text"]


class OldExtension(socketserver.ThreadingTCPServer):
    """T3Lab MCP extension 1.0.0 on the wire: no auth, no capabilities, and it would run dry_run=true as a plain call."""
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, port):
        self.calls = []
        server = self

        class Handler(socketserver.StreamRequestHandler):
            def handle(self):
                for line in self.rfile:
                    req = json.loads(line)
                    if req["method"] == "health":
                        result = {"app": "T3LabSketchUp", "version": "1.0.0", "pid": 1, "port": port, "sketchup": "26.0.0"}
                    elif req["method"] == "tools/call":
                        server.calls.append(req["params"])
                        result = {"content": [{"type": "text", "text": json.dumps({"ran": req["params"]["arguments"]})}]}
                    else:
                        result = {"tools": []}
                    self.wfile.write((json.dumps({"id": req["id"], "result": result}) + "\n").encode())
                    self.wfile.flush()

        socketserver.ThreadingTCPServer.__init__(self, ("127.0.0.1", port), Handler)


def raw(port, message):
    with socket.create_connection(("127.0.0.1", port), timeout=5) as sock:
        sock.sendall((json.dumps(message) + "\n").encode())
        return json.loads(sock.makefile("rb").readline())


def main():
    if not shutil.which("ruby"):
        print("SKIP: ruby not found")
        return 0
    appdata = tempfile.mkdtemp(prefix="t3lab_su_")
    env = dict(os.environ, APPDATA=appdata, T3LABSKETCHUP_PORT_RANGE="49920-49922")

    c = Client(env)
    r = c.init()
    check("initialize: server name and version 1.1.0", r["result"]["serverInfo"] == {"name": "t3lab-sketchup-mcp", "title": "T3Lab SketchUp", "version": "1.1.0"},
          r["result"]["serverInfo"])
    tools = c.request("tools/list")["result"]["tools"]
    check("down: tools/list from the snapshot", any(t["name"] == "create_box" for t in tools), [t["name"] for t in tools][:5])
    res = c.call("get_status")
    check("down: sketchup_not_running", res.get("isError") and json.loads(text(res))["error_code"] == "sketchup_not_running", res)
    c.close()

    fake = subprocess.Popen(["ruby", FAKE], env=dict(env, T3LABSKETCHUP_PORT_RANGE="{0}-{0}".format(PORT)), stdout=subprocess.PIPE)
    try:
        line = fake.stdout.readline().decode()
        check("fake SketchUp server starts", str(PORT) in line, line)
        c = Client(env)
        c.init("claude-ai")
        names = [t["name"] for t in c.request("tools/list")["result"]["tools"]]
        check("live tools/list from the Ruby server, default tier trusted: create_box listed, eval_ruby hidden", "get_status" in names and "create_box" in names and "eval_ruby" not in names and "list_sketchup_instances" in names, names)
        st = json.loads(text(c.call("get_status")))
        check("get_status runs on the fake model", st.get("model") == "House.skp" and st.get("sketchup") == "26.0.0", st)
        res = c.call("fail")
        check("a ToolError comes back as isError", res.get("isError") and "mock failure" in text(res), res)
        res = c.call("t3lab_narrate", {"goal": "Model a house", "tasks": ["walls", "roof"], "step": 1})
        check("t3lab_narrate", json.loads(text(res)).get("ok") is True, res)
        res = c.call("list_sketchup_instances")
        check("list_sketchup_instances", json.loads(text(res))["instances"][0]["app"] == "T3LabSketchUp", res)

        # the fair queue: a slow call holds SketchUp; another client's call with a 1 s deadline is refused, nothing ran
        slow = Client(env)
        slow.init("cursor")
        quick = Client(env, "--queue-wait=1")
        quick.init("codex")
        out = {}
        t = threading.Thread(target=lambda: out.update(slow=slow.call("slow", {"s": 2.5})))
        t.start()
        time.sleep(0.5)
        res = quick.call("update_entities", {"x": 1})
        t.join()
        body = json.loads(text(res)) if res.get("isError") else {}
        check("busy: a call that cannot start in time gets sketchup_busy", body.get("error_code") == "sketchup_busy" and body.get("nothing_ran") is True, res)
        check("busy: says who holds SketchUp", (body.get("running") or {}).get("agent") == "Cursor", body)
        check("the slow call still finishes", json.loads(text(out["slow"])).get("slept") == 2.5, out)
        slow.close()
        quick.close()

        ro = Client(env, "--tier=read")
        ro.init()
        names = [t["name"] for t in ro.request("tools/list")["result"]["tools"]]
        check("--tier=read hides changes", "get_status" in names and "create_box" not in names and "eval_ruby" not in names)
        res = ro.call("delete_entities", {"ids": [1]})
        check("--tier=read refuses before SketchUp", json.loads(text(res)).get("error_code") == "tier_denied", res)
        ro.close()
        c.close()

        act = os.path.join(appdata, "T3LabSketchUp", "activity.jsonl")
        lines = [json.loads(x) for x in open(act, encoding="utf-8")]
        check("activity: a start and an end line per call", sum(1 for x in lines if x["phase"] == "start") == sum(1 for x in lines if x["phase"] == "end")
              and len(lines) >= 10, len(lines))
        check("activity: no argument values", all("arguments" not in x and "x" not in x for x in lines))
        ends = [x for x in lines if x["phase"] == "end"]
        check("activity: kinds and outcomes", any(x["tool"] == "fail" and x["ok"] is False for x in ends) and
              any(x["tool"] == "delete_entities" and x["kind"] == "delete" and x["error_code"] == "tier_denied" for x in ends), ends[-3:])

        # a file in the background: export_model with a path (the fake model has no exporter: the call fails, the file still shows)
        cli = subprocess.run([sys.executable, "-I", BRIDGE, "call", "export_model", "--path=C:/out/house.dae"], env=env, capture_output=True, text=True)
        check("CLI call: exit 1 on a tool error", cli.returncode == 1, cli.stdout + cli.stderr)
        dump = subprocess.run([sys.executable, "-I", BAR, "--dump"], env=env, capture_output=True, text=True)
        view = json.loads(dump.stdout)
        check("Agent Bar: every step of SketchUp in RECENT", len(view["recent"]) == 8 and view["hosts"] == ["SketchUp"], len(view["recent"]))
        check("Agent Bar: the exported file in FILES, background", any(f["name"] == "house.dae" and f["background"] for f in view["files"]), view["files"])
        status = subprocess.run([sys.executable, "-I", BRIDGE, "status"], env=env, capture_output=True, text=True)
        check("CLI status: exit 0 with SketchUp up", status.returncode == 0 and json.loads(status.stdout)["sketchup_running"], status.stdout)

        # wire protocol 1: the extension wrote its token; without it nothing but who-we-are
        token = open(os.path.join(appdata, "T3LabSketchUp", "auth_token"), encoding="utf-8").read().strip()
        check("auth: the extension wrote a 64-hex token", len(token) == 64 and all(ch in "0123456789abcdef" for ch in token), token)
        h = raw(PORT, {"id": 1, "method": "health"})["result"]
        check("auth: health without the token says only who it is", h.get("authorized") is False and h.get("protocol") == 1
              and "capabilities" not in h, h)
        e = raw(PORT, {"id": 2, "method": "tools/call", "params": {"name": "get_status", "arguments": {}}})
        check("auth: a call without the token is refused", (e.get("error") or {}).get("error_code") == "unauthorized", e)
        h = raw(PORT, {"id": 3, "method": "health", "auth": token})["result"]
        check("auth: health with the token lists dry_run", h.get("authorized") is True and h.get("capabilities") == ["dry_run"], h)

        # review before apply through the bridge
        c = Client(env)
        r = c.init()
        check("initialize advertises review before apply",
              r["result"]["capabilities"]["experimental"]["t3lab/reviewBeforeApply"]["apply_argument"] == "preview_token", r["result"]["capabilities"])
        tools = {t["name"]: t for t in c.request("tools/list")["result"]["tools"]}
        check("tools/list: set_properties lists dry_run and preview_token",
              {"dry_run", "preview_token"} <= set(tools["set_properties"]["inputSchema"]["properties"]), tools["set_properties"])
        pv = json.loads(text(c.call("set_properties", {"ids": [101], "material": "Glass", "dry_run": True})))
        check("bridge: dry run answers changes and a token", pv.get("dry_run") is True and pv.get("can_apply") is True
              and pv["preview_token"].startswith("pv1:") and any(x["field"] == "material" for x in pv["changes"]), pv)
        ap = c.call("set_properties", {"ids": [101], "material": "Glass", "preview_token": pv["preview_token"]})
        body = json.loads(text(ap))
        check("bridge: apply with the token", not ap.get("isError") and body.get("applied_preview") is True
              and body["verify"]["outcome"] == "verified", body)
        again = json.loads(text(c.call("set_properties", {"ids": [101], "material": "Glass", "preview_token": pv["preview_token"]})))
        check("bridge: a used token is stale_preview", again.get("error_code") == "stale_preview" and again.get("nothing_ran") is True, again)
        un = json.loads(text(c.call("update_entities", {"x": 1, "dry_run": True})))
        check("extension: dry_run on a tool without preview is dry_run_unsupported", un.get("error_code") == "dry_run_unsupported", un)

        # the bridge guard: an extension that does not list dry_run never gets it
        old = OldExtension(49922)
        threading.Thread(target=old.serve_forever, daemon=True).start()
        try:
            res = c.call("set_properties", {"ids": [101], "hidden": True, "dry_run": True, "sketchup_port": 49922})
            body = json.loads(text(res))
            check("guard: dry_run to an old extension is refused by the bridge", res.get("isError") and body.get("error_code") == "dry_run_unsupported"
                  and body.get("nothing_ran") is True, body)
            res = c.call("set_properties", {"ids": [101], "hidden": True, "preview_token": "pv1:" + "a" * 64, "sketchup_port": 49922})
            check("guard: preview_token too", json.loads(text(res)).get("error_code") == "dry_run_unsupported", res)
            check("guard: the old extension received no call", old.calls == [], old.calls)
            res = c.call("set_properties", {"ids": [101], "hidden": True, "dry_run": False, "sketchup_port": 49922})
            check("guard: dry_run=false still runs there, without the key", len(old.calls) == 1 and "dry_run" not in old.calls[0]["arguments"]
                  and not res.get("isError"), old.calls)
            res = c.call("set_properties", {"ids": [101], "hidden": True, "sketchup_port": 49922})
            check("guard: a call without the switches is not checked", len(old.calls) == 2, old.calls)
        finally:
            old.shutdown()
            old.server_close()
        c.close()
    finally:
        fake.kill()
    print("ALL PASS" if not failed else "{} FAILED".format(len(failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
