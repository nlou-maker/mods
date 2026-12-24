#!/usr/bin/env python3
"""Switchboard: a button board on your tablet that controls your Mac.

Runs on the Mac. Serves the board to any browser on the same Wi-Fi and runs
the actions (open app, run Shortcut, open link, Mac controls) when a tile is tapped.
Standard library only.
"""
import errno
import glob
import hashlib
import json
import os
import re
import secrets
import socket
import subprocess
import sys
import threading
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ROOT = os.path.dirname(os.path.abspath(__file__))
WEB = os.path.join(ROOT, "web")
DATA = os.path.join(ROOT, "data")
ICONS = os.path.join(DATA, "icons")
CONFIG_FILE = os.path.join(DATA, "board.json")
TOKENS_FILE = os.path.join(DATA, "devices.json")
PORT = int(os.environ.get("SWITCHBOARD_PORT", "8484"))
DRY_RUN = os.environ.get("SWITCHBOARD_DRY_RUN") == "1"  # log actions instead of running them (tests)

APP_DIRS = ["/Applications", "/Applications/Utilities", "/System/Applications",
            "/System/Applications/Utilities", os.path.expanduser("~/Applications")]

# Fixed list: the tablet can only ask for these by key, never send a command.
SYSTEM_ACTIONS = {
    "volume_up": ["osascript", "-e", "set volume output volume ((output volume of (get volume settings)) + 6)"],
    "volume_down": ["osascript", "-e", "set volume output volume ((output volume of (get volume settings)) - 6)"],
    "mute": ["osascript", "-e", "set volume output muted (not (output muted of (get volume settings)))"],
    "mission_control": ["open", "-a", "Mission Control"],
    "sleep_display": ["pmset", "displaysleepnow"],
}

MIME = {".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript",
        ".png": "image/png", ".svg": "image/svg+xml", ".webmanifest": "application/manifest+json"}

PAIR_CODE = f"{secrets.randbelow(10**6):06d}"
failed_pairs = 0
lock = threading.Lock()


# ---------- storage ----------

def read_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return default


def write_json(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(value, f, indent=2)
    os.replace(tmp, path)  # atomic, so a crash never leaves a half-written board


# ---------- validation (trust boundary) ----------

URL_RE = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")


def valid_app_path(path):
    # Judge the path as listed (Safari in /Applications is a link into a system folder); normpath drops "..".
    path = os.path.normpath(path)
    return path.endswith(".app") and os.path.dirname(path) in APP_DIRS and os.path.isdir(path)


def valid_link(url):
    return bool(URL_RE.match(url)) and not url.lower().startswith(("file:", "javascript:")) and len(url) < 2048


def command_for(tile_type, target):
    """Return the argv to run for a tile, or raise ValueError. Never uses a shell."""
    if not isinstance(target, str) or not target:
        raise ValueError("missing target")
    if tile_type == "app":
        if not valid_app_path(target):
            raise ValueError("not an installed app")
        return ["open", "-a", os.path.normpath(target)]
    if tile_type == "shortcut":
        if len(target) > 200 or "\n" in target:
            raise ValueError("bad shortcut name")
        return ["shortcuts", "run", target]
    if tile_type == "link":
        if not valid_link(target):
            raise ValueError("bad link")
        return ["open", target]
    if tile_type == "system":
        if target not in SYSTEM_ACTIONS:
            raise ValueError("unknown control")
        return SYSTEM_ACTIONS[target]
    raise ValueError("unknown tile type")


def valid_config(cfg):
    if not isinstance(cfg, dict) or not isinstance(cfg.get("pages"), list) or not cfg["pages"]:
        return False
    for page in cfg["pages"]:
        if not isinstance(page, dict) or not isinstance(page.get("tiles"), list):
            return False
        for t in page["tiles"]:
            if not isinstance(t, dict) or t.get("type") not in ("app", "shortcut", "link", "system"):
                return False
    return len(json.dumps(cfg)) < 500_000


# ---------- Mac lookups ----------

def list_apps():
    seen, apps = set(), []
    for d in APP_DIRS:
        for path in sorted(glob.glob(os.path.join(d, "*.app"))):
            name = os.path.basename(path)[:-4]
            if name not in seen:
                seen.add(name)
                apps.append({"name": name, "path": path})
    return sorted(apps, key=lambda a: a["name"].lower())


def list_shortcuts():
    try:
        out = subprocess.run(["shortcuts", "list"], capture_output=True, text=True, timeout=10).stdout
        return [line.strip() for line in out.splitlines() if line.strip()]
    except (OSError, subprocess.TimeoutExpired):
        return []


# Asks macOS for the icon Finder shows, so apps that ship only an asset catalog work too.
ICON_JS = """
ObjC.import('AppKit');
function run(argv) {
  const img = $.NSWorkspace.sharedWorkspace.iconForFile(argv[0]);
  img.size = $.NSMakeSize(256, 256);
  const cg = img.CGImageForProposedRectContextHints(null, $.NSGraphicsContext.currentContext, $({}));
  const png = $.NSBitmapImageRep.alloc.initWithCGImage(cg).representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $());
  return png.writeToFileAtomically(argv[1], true);
}
"""


def app_icon(app_path):
    """Render the app's icon to a cached PNG. Returns the PNG path or None."""
    out = os.path.join(ICONS, hashlib.sha1(app_path.encode()).hexdigest() + ".png")
    if not os.path.exists(out):
        os.makedirs(ICONS, exist_ok=True)
        try:
            subprocess.run(["osascript", "-l", "JavaScript", "-e", ICON_JS, app_path, out],
                           capture_output=True, timeout=15)
        except (OSError, subprocess.TimeoutExpired):
            return None
    return out if os.path.exists(out) else None


def default_board():
    apps = {a["name"]: a["path"] for a in list_apps()}
    wanted = ["Safari", "Google Chrome", "Mail", "Messages", "Notes", "Calendar", "Notion",
              "Music", "Photos", "Finder", "Claude", "System Settings"]
    tiles = [{"id": secrets.token_hex(4), "type": "app", "label": n, "target": apps[n]}
             for n in wanted if n in apps][:10]
    tiles.append({"id": secrets.token_hex(4), "type": "link", "label": "Google", "target": "https://www.google.com",
                  "emoji": "🔎", "color": "#3b82f6"})
    controls = [("volume_down", "Volume down", "🔉", "#64748b"), ("volume_up", "Volume up", "🔊", "#64748b"),
                ("mute", "Mute", "🔇", "#64748b"), ("mission_control", "Mission Control", "🪟", "#8b5cf6"),
                ("sleep_display", "Sleep display", "🌙", "#0f766e")]
    return {"version": 1, "tileSize": "m", "pages": [
        {"id": secrets.token_hex(4), "name": "Apps", "tiles": tiles},
        {"id": secrets.token_hex(4), "name": "Controls", "tiles": [
            {"id": secrets.token_hex(4), "type": "system", "label": l, "target": k, "emoji": e, "color": c}
            for k, l, e, c in controls]},
    ]}


def local_addresses():
    addrs = []
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("10.255.255.255", 1))  # no packet is sent; this just picks the LAN interface
            addrs.append(s.getsockname()[0])
    except OSError:
        pass
    try:
        host = subprocess.run(["scutil", "--get", "LocalHostName"], capture_output=True, text=True,
                              timeout=5).stdout.strip()
        if host:
            addrs.append(host + ".local")
    except (OSError, subprocess.TimeoutExpired):
        pass
    return [f"http://{a}:{PORT}" for a in addrs]


def mac_name():
    try:
        return subprocess.run(["scutil", "--get", "ComputerName"], capture_output=True, text=True,
                              timeout=5).stdout.strip() or "Mac"
    except (OSError, subprocess.TimeoutExpired):
        return "Mac"


# ---------- HTTP ----------

class Handler(BaseHTTPRequestHandler):
    server_version = "Switchboard"

    def log_message(self, fmt, *args):  # keep the Terminal window readable
        pass

    def is_local(self):
        # Host check stops other websites from reaching this via DNS rebinding.
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
        return self.client_address[0] in ("127.0.0.1", "::1", "::ffff:127.0.0.1") and host in ("localhost", "127.0.0.1")

    def from_our_page(self):
        # Browsers only send a custom header cross-site after a CORS preflight we never approve,
        # so this blocks other websites from calling the API (CSRF).
        return self.headers.get("X-Switchboard") == "1"

    def token(self):
        c = SimpleCookie(self.headers.get("Cookie", ""))
        return c["sb_token"].value if "sb_token" in c else ""

    def authed(self):
        if self.is_local():
            return True
        tok = self.token()
        return bool(tok) and any(secrets.compare_digest(tok, t) for t in read_json(TOKENS_FILE, {}))

    def send(self, code, body=b"", ctype="application/json", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n > 1_000_000:
            raise ValueError("too large")
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/api/status":
            return self.send(200, {"mac": mac_name(), "paired": self.authed(), "local": self.is_local(),
                                   "pairCode": PAIR_CODE if self.is_local() else None,
                                   "addresses": local_addresses() if self.is_local() else []})
        if url.path.startswith("/api/"):
            if url.path != "/api/icon" and not self.from_our_page():
                return self.send(403, {"error": "forbidden"})
            if not self.authed():
                return self.send(401, {"error": "not paired"})
            if url.path == "/api/board":
                with lock:
                    board = read_json(CONFIG_FILE, None)
                    if board is None:
                        board = default_board()
                        write_json(CONFIG_FILE, board)
                return self.send(200, board)
            if url.path == "/api/apps":
                return self.send(200, list_apps())
            if url.path == "/api/shortcuts":
                return self.send(200, list_shortcuts())
            if url.path == "/api/icon":
                path = parse_qs(url.query).get("path", [""])[0]
                png = app_icon(os.path.realpath(path)) if valid_app_path(path) else None
                if not png:
                    return self.send(404, {"error": "no icon"})
                with open(png, "rb") as f:
                    return self.send(200, f.read(), "image/png", {"Cache-Control": "max-age=604800"})
            return self.send(404, {"error": "not found"})
        # static files
        rel = "index.html" if url.path in ("", "/") else url.path.lstrip("/")
        full = os.path.realpath(os.path.join(WEB, rel))
        if not full.startswith(os.path.realpath(WEB) + os.sep) or not os.path.isfile(full):
            return self.send(404, b"Not found", "text/plain")
        with open(full, "rb") as f:
            self.send(200, f.read(), MIME.get(os.path.splitext(full)[1], "application/octet-stream"))

    def do_POST(self):
        global PAIR_CODE, failed_pairs
        if not self.from_our_page():
            return self.send(403, {"error": "forbidden"})
        try:
            data = self.body()
        except (ValueError, json.JSONDecodeError):
            return self.send(400, {"error": "bad request"})
        path = urlparse(self.path).path

        if path == "/api/pair":
            with lock:
                if secrets.compare_digest(str(data.get("code", "")), PAIR_CODE):
                    tok = secrets.token_urlsafe(32)
                    devices = read_json(TOKENS_FILE, {})
                    devices[tok] = {"name": str(data.get("device", "Tablet"))[:60]}
                    write_json(TOKENS_FILE, devices)
                    failed_pairs = 0
                    return self.send(200, {"ok": True}, headers={
                        "Set-Cookie": f"sb_token={tok}; Path=/; Max-Age=315360000; HttpOnly; SameSite=Strict"})
                failed_pairs += 1
                if failed_pairs >= 5:  # stop guessing: new code after 5 misses
                    PAIR_CODE, failed_pairs = f"{secrets.randbelow(10**6):06d}", 0
                    print(f"\n  Too many wrong codes. New pairing code: {PAIR_CODE}\n", flush=True)
            return self.send(403, {"error": "wrong code"})

        if not self.authed():
            return self.send(401, {"error": "not paired"})

        if path == "/api/board":
            if not valid_config(data):
                return self.send(400, {"error": "invalid board"})
            with lock:
                write_json(CONFIG_FILE, data)
            return self.send(200, {"ok": True})

        if path == "/api/run":
            try:
                argv = command_for(data.get("type"), data.get("target"))
            except ValueError as e:
                return self.send(400, {"error": str(e)})
            if DRY_RUN:
                print("DRY RUN:", argv, flush=True)
                return self.send(200, {"ok": True, "dryRun": argv})
            try:
                if data.get("type") == "shortcut":
                    subprocess.Popen(argv, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)  # may run long
                    return self.send(200, {"ok": True})
                r = subprocess.run(argv, capture_output=True, text=True, timeout=15)
            except (OSError, subprocess.TimeoutExpired) as e:
                return self.send(500, {"error": str(e)})
            if r.returncode != 0:
                return self.send(500, {"error": (r.stderr or "failed").strip()[:300]})
            return self.send(200, {"ok": True})

        return self.send(404, {"error": "not found"})


def main():
    os.makedirs(DATA, exist_ok=True)
    try:
        server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    except OSError as e:
        if e.errno == errno.EADDRINUSE:
            sys.exit(f"Switchboard is already running (maybe in the background). Open http://localhost:{PORT}")
        sys.exit(f"Could not start on port {PORT}: {e}")
    print("\n  Switchboard is running." + ("  (dry run: actions are only logged)" if DRY_RUN else ""))
    print(f"  On this Mac:   http://localhost:{PORT}")
    for a in local_addresses():
        print(f"  On the tablet: {a}")
    print(f"  Pairing code:  {PAIR_CODE}\n  Keep this window open. Press Ctrl+C to stop.\n", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
