#!/usr/bin/env python3
# Run on the laptop as root:  jf-move-origin.py http://server.lan:8096
# Moves Jellyfin Desktop to a new server address WITHOUT losing the login or the TV/gamepad settings.
# The web client keeps everything in localStorage, which is per ORIGIN (scheme+host+port), so changing
# `userWebClient` alone looks like a fresh install. This copies the whole localStorage from the old origin to
# the new one over the DevTools websocket (same method as jf-set-gamepad.py), rewriting the saved server address.
# Backups: the old localStorage dump (root-only, 600, contains the access token) and the .conf (next to it).
import base64, json, os, re, socket, struct, subprocess, sys, time, urllib.request

NEW = sys.argv[1].rstrip("/")
ENV = {"XDG_RUNTIME_DIR": "/run/user/1000", "WAYLAND_DISPLAY": "wayland-1", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus", "HOME": "/home/tv"}
envs = " ".join("%s=%s" % kv for kv in ENV.items())
CONF = [os.path.join(r, "jellyfin-desktop.conf") for r in
        [os.path.join("/home/tv/.local/share/jellyfin-desktop/profiles", d) for d in os.listdir("/home/tv/.local/share/jellyfin-desktop/profiles")]
        if os.path.exists(os.path.join(r, "jellyfin-desktop.conf"))][0]
BACKUP = "/root/jf-localstorage-backup.json"


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout.strip()


class WS:
    def __init__(self, url):
        host, rest = url[5:].split("/", 1); h, p = host.split(":")
        self.s = socket.create_connection((h, int(p)), timeout=15)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET /%s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (rest, host, key)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf: buf += self.s.recv(1024)
        self.n = 0

    def call(self, method, **params):
        self.n += 1
        msg = json.dumps({"id": self.n, "method": method, "params": params}).encode()
        mask = os.urandom(4); l = len(msg)
        hdr = bytes([0x81]) + (bytes([0x80 | l]) if l < 126 else bytes([0x80 | 126]) + struct.pack(">H", l) if l < 65536 else bytes([0x80 | 127]) + struct.pack(">Q", l))
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(msg)))
        while True:
            m = json.loads(self._read())
            if m.get("id") == self.n: return m

    def _read(self):
        def rn(n):
            d = b""
            while len(d) < n:
                c = self.s.recv(n - len(d))
                if not c: raise EOFError
                d += c
            return d
        data = b""
        while True:
            b1, b2 = rn(2); ln = b2 & 0x7f
            if ln == 126: ln = struct.unpack(">H", rn(2))[0]
            elif ln == 127: ln = struct.unpack(">Q", rn(8))[0]
            data += rn(ln)
            if b1 & 0x80: return data.decode()


def stop_app():
    sh("pkill -u tv -f 'jellyfin-desktop' ; sleep 3; pkill -9 -u tv -f jellyfin-desktop"); time.sleep(2)


def start_app(debug):
    dbg = "QTWEBENGINE_REMOTE_DEBUGGING=127.0.0.1:9222 " if debug else ""
    subprocess.Popen("su tv -s /bin/bash -c 'cd /home/tv; %s %ssetsid jellyfin-desktop --fullscreen --tv >/tmp/jf-debug.log 2>&1 &'" % (envs, dbg), shell=True)


def page(prefix, tries=60):
    for _ in range(tries):
        time.sleep(1)
        try:
            for p in json.load(urllib.request.urlopen("http://127.0.0.1:9222/json", timeout=3)):
                if p.get("type") == "page" and p.get("url", "").startswith(prefix): return p
        except Exception: pass
    return None


def ev(ws, expr):
    return ws.call("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)["result"]["result"].get("value")


conf = open(CONF).read()
old = re.search(r'"userWebClient":\s*"([^"]+)"', conf).group(1)
print("old address:", old, "-> new:", NEW)

print("1/3 reading localStorage from the old origin")
stop_app(); start_app(True)
p = page(old)
if not p: sys.exit("old page did not load; nothing changed")
time.sleep(4)
ws = WS(p["webSocketDebuggerUrl"])
dump = json.loads(ev(ws, "JSON.stringify(Object.assign({}, localStorage))"))
fd = os.open(BACKUP, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600); os.write(fd, json.dumps(dump).encode()); os.close(fd)
print("   %d keys saved to %s; has credentials: %s" % (len(dump), BACKUP, "jellyfin_credentials" in dump))
if "jellyfin_credentials" not in dump: sys.exit("no saved login found, refusing to continue (nothing changed)")

print("2/3 pointing the app at the new address and restoring localStorage")
stop_app()
open(CONF + ".bak-ip", "w").write(conf)
open(CONF, "w").write(conf.replace(old, NEW))
start_app(True)
p = page(NEW)
if not p:
    open(CONF, "w").write(conf)
    sys.exit("new address did not load in the app; conf restored to the old address")
time.sleep(4)
ws = WS(p["webSocketDebuggerUrl"])
oldhost = re.sub(r"^https?://", "", old); newhost = re.sub(r"^https?://", "", NEW)
fixed = {k: (v.replace(old, NEW).replace(oldhost, newhost) if k == "jellyfin_credentials" else v) for k, v in dump.items()}
ev(ws, "(()=>{const d=JSON.parse(%s); for (const k in d) localStorage.setItem(k,d[k]); return Object.keys(d).length})()" % json.dumps(json.dumps(fixed)))
ws.call("Page.reload"); time.sleep(8)
ws = WS(page(NEW)["webSocketDebuggerUrl"])
res = ev(ws, "JSON.stringify({href: location.href.split('#')[0], hash: location.hash.slice(0,30), logged_in: !!(window.ApiClient && ApiClient.getCurrentUserId && ApiClient.getCurrentUserId()), layout: localStorage.getItem('layout'), pad: localStorage.getItem('enableGamepad'), keys: Object.keys(localStorage).length})")
print("   after reload:", res)

print("3/3 restarting the app normally")
stop_app(); start_app(False)
time.sleep(5); print("running:", sh("pgrep -u tv -f 'jellyfin-desktop --fullscreen' | head -1"))
