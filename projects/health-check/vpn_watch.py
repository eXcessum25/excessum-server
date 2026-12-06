#!/usr/bin/env python3
"""Frequent, quiet VPN watchdog (cron every 15 min; the full health check only runs at 07:30).

Why: a gluetun login failure on 2026-12-06 started ~01:58 and was only reported by the 07:30 morning check, ~5.5 h
later, with indexers auto-suspended and MAM torrents inactive meanwhile.

Prints NOTHING when all is well (cron then sends nothing). Prints an alert when:
  - gluetun is missing/unhealthy, or any container sharing its network is not running, on 2 consecutive runs
    (~15-30 min; avoids alerting on a normal reconnect), then again every 6 h while it persists;
  - and one 'recovered' line when it comes back after an alert.
Read-only: only `docker ps` and the gluetun log through hermes-docker-logs.
State: ~/.hermes/cache/vpn_watch.json
"""
import glob
import json
import os
import re
import subprocess
import time

os.environ.setdefault("DOCKER_HOST", "tcp://127.0.0.1:2375")
STATE = "/srv/hermes/.hermes/cache/vpn_watch.json"
REPEAT_S = 6 * 3600


def run(cmd, timeout=60):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout + r.stderr
    except Exception as e:  # noqa
        return 1, str(e)


def dependents():
    """Containers whose compose service uses network_mode service:gluetun (ignores commented-out services)."""
    run_sh = open("/srv/excessum-server/run.sh").read()
    names = []
    for f in glob.glob("/srv/excessum-server/docker/docker-compose.*.yml"):
        if os.path.basename(f) not in run_sh:
            continue
        cur = None
        for line in open(f):
            if line.lstrip().startswith("#"):
                continue
            m = re.match(r"\s+container_name:\s*(\S+)", line)
            if m:
                cur = m.group(1)
            if cur and re.search(r"network_mode:\s*[\"']?service:gluetun", line):
                names.append(cur)
    return names


def problems():
    rc, out = run(["docker", "ps", "-a", "--format", "{{json .}}"])
    if rc != 0:
        return [f"docker ps failed: {out.strip()[:120]}"]
    ps = {}
    for line in out.splitlines():
        if line.strip():
            c = json.loads(line)
            ps[c["Names"]] = c
    probs = []
    g = ps.get("gluetun")
    if g is None or g["State"] != "running":
        probs.append(f"gluetun is not running ({g['Status'] if g else 'missing'})")
    elif "(healthy)" not in g["Status"]:
        _rc, log = run(["hermes-docker-logs", "gluetun", "200"], timeout=60)
        auth = log.count("AUTH_FAILED")
        why = f"; {auth} AUTH_FAILED in its recent log (VPN login rejected)" if auth else ""
        probs.append(f"gluetun is not healthy ({g['Status']}){why}")
    down = [n for n in dependents() if n in ps and ps[n]["State"] != "running"]
    if down:
        probs.append("not running behind the VPN: " + ", ".join(down) + " (after a gluetun recreate they must be recreated too)")
    return probs


def main():
    try:
        st = json.load(open(STATE))
    except Exception:  # noqa
        st = {}
    now = time.time()
    probs = problems()
    if not probs:
        if st.get("alerted"):
            print("✅ VPN is back: gluetun healthy and its containers are running.")
        st = {"bad_runs": 0, "alerted": False, "last_alert": 0}
    else:
        st["bad_runs"] = st.get("bad_runs", 0) + 1
        if st["bad_runs"] >= 2 and now - st.get("last_alert", 0) >= REPEAT_S:
            print("⚠️ VPN problem (needs attention):\n- " + "\n- ".join(probs)
                  + "\n\nWhile gluetun is down: no downloads/Live TV, and Prowlarr suspends the indexers (clear with an indexer test).")
            st["alerted"], st["last_alert"] = True, now
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    json.dump(st, open(STATE, "w"))


if __name__ == "__main__":
    main()
