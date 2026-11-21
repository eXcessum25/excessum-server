#!/usr/bin/env python3
# Run on the laptop as root. Restarts jellyfin-desktop with a debug port, sets web-client localStorage, restarts normally.
import json, os, socket, subprocess, time, base64, struct, urllib.request, sys

ENV = {"XDG_RUNTIME_DIR": "/run/user/1000", "WAYLAND_DISPLAY": "wayland-1", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus", "HOME": "/home/tv"}
def sh(cmd): return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout.strip()
def as_tv(cmd, extra=""): return "su tv -s /bin/bash -c '%s %s'" % (" ".join("export %s=%s;" % kv for kv in ENV.items()), cmd)

class WS:
    def __init__(self, url):
        host, rest = url[5:].split("/", 1); h, p = host.split(":")
        self.s = socket.create_connection((h, int(p)), timeout=10)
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

print("stopping jellyfin-desktop"); sh("pkill -u tv -f 'jellyfin-desktop' ; sleep 3; pkill -9 -u tv -f jellyfin-desktop")
time.sleep(2)
envs = " ".join("%s=%s" % kv for kv in ENV.items())
subprocess.Popen("su tv -s /bin/bash -c 'cd /home/tv; %s QTWEBENGINE_REMOTE_DEBUGGING=127.0.0.1:9222 setsid jellyfin-desktop --fullscreen --tv >/tmp/jf-debug.log 2>&1 &'" % envs, shell=True)
pages = []
for _ in range(40):
    time.sleep(1)
    try:
        pages = json.load(urllib.request.urlopen("http://127.0.0.1:9222/json", timeout=3)); 
        if any(p.get("type") == "page" for p in pages): break
    except Exception: pass
print("pages:", [(p.get("type"), p.get("url")[:80]) for p in pages])
for p in pages:
    if p.get("type") != "page": continue
    time.sleep(3)
    ws = WS(p["webSocketDebuggerUrl"])
    r = ws.call("Runtime.evaluate", expression="JSON.stringify({o: location.origin, keys: Object.keys(localStorage).filter(k=>!/token|credential|jellyfin_credentials/i.test(k)), layout: localStorage.getItem('layout'), pad: localStorage.getItem('enableGamepad')})", returnByValue=True)
    print("before:", r["result"]["result"].get("value"))
    if "--apply" in sys.argv:
        ws.call("Runtime.evaluate", expression="(()=>{const k=Object.keys(localStorage).find(k=>/^[0-9a-f]{32}-screensaver$/.test(k)).split('-')[0]; localStorage.setItem('layout','tv'); localStorage.setItem(k+'-enableGamepad','true'); localStorage.setItem('enableGamepad','true');})()")
        r = ws.call("Runtime.evaluate", expression="JSON.stringify(Object.keys(localStorage).filter(k=>/gamepad|^layout$/i.test(k)).map(k=>[k,localStorage.getItem(k)]))", returnByValue=True)
        print("after:", r["result"]["result"].get("value"))
time.sleep(1)
print("restarting normally"); sh("pkill -u tv -f jellyfin-desktop; sleep 3; pkill -9 -u tv -f jellyfin-desktop")
time.sleep(2)
subprocess.Popen("su tv -s /bin/bash -c 'cd /home/tv; %s setsid jellyfin-desktop --fullscreen --tv >/dev/null 2>&1 &'" % envs, shell=True)
time.sleep(4); print("running:", sh("pgrep -u tv -f 'jellyfin-desktop --fullscreen' | head -1"))
