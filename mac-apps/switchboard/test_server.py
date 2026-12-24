"""Self-check for the Mac helper. Run: python3 test_server.py  (nothing is opened on the Mac)."""
import json
import os
import tempfile
import threading
import urllib.error
import urllib.request

import server

tmp = tempfile.mkdtemp()
server.DATA, server.ICONS = tmp, os.path.join(tmp, "icons")
server.CONFIG_FILE, server.TOKENS_FILE = os.path.join(tmp, "board.json"), os.path.join(tmp, "devices.json")
server.DRY_RUN = True

# --- what a tile is allowed to run ---
for bad in [("app", "/etc"), ("app", "/Applications/../etc/x.app"), ("app", ""), ("link", "file:///etc/passwd"),
            ("link", "javascript:alert(1)"), ("link", "example.com"), ("system", "rm -rf /"), ("shortcut", "a\nb"),
            ("nope", "x")]:
    try:
        server.command_for(*bad)
        raise AssertionError(f"should reject {bad}")
    except ValueError:
        pass
assert server.command_for("link", "https://example.com") == ["open", "https://example.com"]
assert server.command_for("link", "notion://x") == ["open", "notion://x"]
assert server.command_for("shortcut", "Focus") == ["shortcuts", "run", "Focus"]
assert server.command_for("system", "mute")[0] == "osascript"
if os.path.isdir("/Applications/Safari.app"):  # a link into a system folder on recent macOS
    assert server.command_for("app", "/Applications/Safari.app") == ["open", "-a", "/Applications/Safari.app"]
if os.path.isdir("/System/Applications/Notes.app"):
    assert server.command_for("app", "/System/Applications/Notes.app")[:2] == ["open", "-a"]
assert not server.valid_config({"pages": []})
assert not server.valid_config({"pages": [{"tiles": [{"type": "evil"}]}]})
assert server.valid_config({"pages": [{"tiles": [{"type": "app"}]}]})

# --- HTTP: pairing, CSRF and DNS-rebinding guards ---
httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
port = httpd.server_address[1]
threading.Thread(target=httpd.serve_forever, daemon=True).start()


def call(path, body=None, host="localhost", header=True, cookie=None):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", method="GET" if body is None else "POST",
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Host", f"{host}:{port}")
    if header:
        req.add_header("X-Switchboard", "1")
    if cookie:
        req.add_header("Cookie", cookie)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers


assert call("/")[0] == 200
assert call("/../server.py")[0] == 404
assert call("/api/board", header=False)[0] == 403, "other websites must not read the board"
assert call("/api/run", {"type": "system", "target": "mute"}, header=False)[0] == 403, "CSRF"
code, body, _ = call("/api/board")
assert code == 200 and json.loads(body)["pages"], "the Mac itself is trusted and gets a default board"

tablet = "192.168.1.20"  # any Host other than localhost is treated as another device
assert call("/api/board", host=tablet)[0] == 401
assert json.loads(call("/api/status", host=tablet)[1])["pairCode"] is None, "code is only shown on the Mac"
assert call("/api/pair", {"code": "nope"}, host=tablet)[0] == 403
code, _, headers = call("/api/pair", {"code": server.PAIR_CODE, "device": "iPad"}, host=tablet)
assert code == 200
cookie = headers["Set-Cookie"].split(";")[0]
assert call("/api/board", host=tablet, cookie=cookie)[0] == 200
code, body, _ = call("/api/run", {"type": "link", "target": "https://example.com"}, host=tablet, cookie=cookie)
assert code == 200 and json.loads(body)["dryRun"] == ["open", "https://example.com"]
assert call("/api/run", {"type": "link", "target": "file:///etc"}, host=tablet, cookie=cookie)[0] == 400
assert call("/api/board", {"pages": []}, host=tablet, cookie=cookie)[0] == 400
assert call("/api/board", host=tablet, cookie="sb_token=forged")[0] == 401

old = server.PAIR_CODE
for _ in range(5):
    call("/api/pair", {"code": "000000" if old != "000000" else "111111"}, host=tablet)
assert server.PAIR_CODE != old or old in ("000000", "111111"), "code changes after 5 wrong guesses"

httpd.shutdown()
print("All checks passed.")
