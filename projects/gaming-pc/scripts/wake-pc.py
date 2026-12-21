#!/usr/bin/env python3
"""Wake the Windows gaming PC with Wake-on-LAN and wait until Sunshine answers.

Usage: python3 -I wake-pc.py [timeout_seconds]   (default 180)
Run on the server. The PC answers no ping (Windows firewall), so "awake" = Sunshine port 47989.
Packets are bound to the Ethernet interface (the server also has Wi-Fi, which must not be used).
"""
import re, socket, subprocess, sys, time

PC_MAC, SUNSHINE_PORT, ETH = "d8:43:ae:a1:69:06", 47989, "enp3s0"
try:   # the router's DNS answers "pc"; the fallback is its last known address
    PC_IP = socket.gethostbyname("pc")
except OSError:
    PC_IP = "192.168.1.207"


def up():
    s = socket.socket(); s.settimeout(1.5)
    try: s.connect((PC_IP, SUNSHINE_PORT)); return True
    except OSError: return False
    finally: s.close()


if up():
    print("already awake"); sys.exit(0)
pkt = b"\xff" * 6 + bytes.fromhex(PC_MAC.replace(":", "")) * 16
ip = re.search(ETH + r"\s+inet (\d+\.\d+\.\d+\.\d+)", subprocess.run(["ip", "-4", "-o", "addr", "show"], capture_output=True, text=True).stdout).group(1)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1); s.bind((ip, 0))
for port in (9, 7):
    for _ in range(3): s.sendto(pkt, ("192.168.1.255", port)); time.sleep(0.2)
s.sendto(pkt, (PC_IP, 9))
t0 = time.time(); limit = int(sys.argv[1]) if len(sys.argv) > 1 else 180
while time.time() - t0 < limit:
    if up(): print("PC up after %d s" % (time.time() - t0)); sys.exit(0)
    time.sleep(2)
print("no response after %d s" % limit); sys.exit(1)
