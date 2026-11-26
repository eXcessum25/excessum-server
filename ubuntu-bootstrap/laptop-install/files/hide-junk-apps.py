#!/usr/bin/env python3
"""Hide developer/utility apps from the Bigscreen home screen (idempotent, run as root).

Bigscreen reads /home/tv/.config/plasma-bigscreen/applications-blacklistrc [Applications] blacklist=
(comma-separated .desktop ids without the suffix). Takes effect when Bigscreen restarts (reboot).
"""
import os

P = "/home/tv/.config/plasma-bigscreen/applications-blacklistrc"
HIDE = ["assistant", "cmake-gui", "designer", "linguist", "lstopo", "qdbusviewer", "qv4l2", "qvidcap",
        "org.kde.plasma.bigscreen.uvcviewer", "org.kde.kdeconnect.nonplasma",
        "org.kde.kdeconnect.app", "org.kde.kdeconnect.sms", "systemsettings", "plasma-bigscreen-swap-session"]
os.makedirs(os.path.dirname(P), exist_ok=True)
lines = open(P).read().split("\n") if os.path.exists(P) else ["[Applications]", "blacklist="]
out = []
for l in lines:
    if l.startswith("blacklist="):
        cur = [x for x in l[len("blacklist="):].split(",") if x]
        l = "blacklist=" + ",".join(cur + [h for h in HIDE if h not in cur])
    out.append(l)
open(P, "w").write("\n".join(out))
os.system("chown -R tv:tv %s" % os.path.dirname(P))
print("hidden:", ", ".join(HIDE))
