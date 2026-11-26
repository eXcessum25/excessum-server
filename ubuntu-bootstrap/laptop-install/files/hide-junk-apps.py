#!/usr/bin/env python3
"""Hide developer/utility apps from the Bigscreen home screen (idempotent, run as root).

Editing Bigscreen's own applications-blacklistrc does NOT stick: Bigscreen keeps the list in memory
and rewrites the file when it exits, undoing outside edits. So instead each unwanted app gets a user-level
copy of its .desktop file with NoDisplay=true in /home/tv/.local/share/applications/ (these override
the system entries), then the KDE service cache is rebuilt. Reboot (or restart Bigscreen) to apply.
"""
import os, re, subprocess

SRC = "/usr/share/applications"
DST = "/home/tv/.local/share/applications"
HIDE = ["assistant", "cmake-gui", "designer", "linguist", "lstopo", "qdbusviewer", "qv4l2", "qvidcap",
        "org.kde.plasma.bigscreen.uvcviewer", "org.kde.kdeconnect.nonplasma"]
os.makedirs(DST, exist_ok=True)
done = []
for h in HIDE:
    src = os.path.join(SRC, h + ".desktop")
    if not os.path.exists(src):
        continue
    text = open(src).read()
    text = re.sub(r"(?m)^NoDisplay=.*\n", "", text)
    text = re.sub(r"(?m)^(\[Desktop Entry\]\n)", r"\1NoDisplay=true\n", text, count=1)
    open(os.path.join(DST, h + ".desktop"), "w").write(text)
    done.append(h)
subprocess.run(["chown", "-R", "tv:tv", "/home/tv/.local/share/applications"])
subprocess.run(["su", "tv", "-s", "/bin/bash", "-c", "kbuildsycoca6 >/dev/null 2>&1"])
print("hidden:", ", ".join(done))
