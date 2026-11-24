#!/usr/bin/env python3
"""Disable VacuumTube's L3 = mute binding (it fights the tv-volume script, which uses L3/R3).

VacuumTube's preload/modules/controller-support.js maps the L3 gamepad button (32778) to its own
"mute" key code 16000. This rewrites that one entry in /opt/VacuumTube/resources/app.asar to a key
code nothing handles (16999). Same byte length, so the asar offsets stay valid; the file's sha256
in the asar header is updated too. Select/Start (app volume) are left alone.

Idempotent. Run as root on the laptop. Re-run after a vacuumtube-bin upgrade (the pacman hook
files/vacuumtube-no-l3.hook does that automatically). Backup: app.asar.orig (first run only).
"""
import hashlib, json, os, shutil, struct, sys

ASAR = "/opt/VacuumTube/resources/app.asar"
OLD = b"32778: 16000   //l3     -> vt mute"
NEW = b"32778: 16999   //l3     -> none   "
assert len(OLD) == len(NEW)

with open(ASAR, "rb") as f:
    data = bytearray(f.read())
_, hsz, _, jsz = struct.unpack("<IIII", data[:16])
hdr_raw = bytes(data[16:16 + jsz])
base = 8 + hsz
hdr = json.loads(hdr_raw)
node = hdr["files"]["src"]["files"]["preload"]["files"]["modules"]["files"]["controller-support.js"]
off, size = base + int(node["offset"]), node["size"]
body = bytes(data[off:off + size])

if NEW in body:
    print("already patched"); sys.exit(0)
if OLD not in body:
    print("pattern not found: VacuumTube changed, check controller-support.js by hand"); sys.exit(1)

if not os.path.exists(ASAR + ".orig"):
    shutil.copy2(ASAR, ASAR + ".orig")

new_body = body.replace(OLD, NEW)
old_hash = node["integrity"]["hash"]
new_hash = hashlib.sha256(new_body).hexdigest()
block = node["integrity"]["blockSize"]
new_blocks = [hashlib.sha256(new_body[i:i + block]).hexdigest() for i in range(0, len(new_body), block)]
old_blocks = node["integrity"]["blocks"]
new_hdr = hdr_raw.replace(old_hash.encode(), new_hash.encode())
for o, n in zip(old_blocks, new_blocks):
    new_hdr = new_hdr.replace(o.encode(), n.encode(), 1) if o != old_hash else new_hdr
assert len(new_hdr) == len(hdr_raw)

data[off:off + size] = new_body
data[16:16 + jsz] = new_hdr
tmp = ASAR + ".new"
with open(tmp, "wb") as f:
    f.write(data)
shutil.copymode(ASAR, tmp)
os.replace(tmp, ASAR)
print("patched: L3 no longer mutes VacuumTube. Restart VacuumTube.")
