#!/usr/bin/env python3
"""Heart Alan's watchlist shows in Jellyfin (user newteh) once they have an episode there.

Prints one line per show hearted (cron no_agent job: empty stdout = send nothing).
State in ~/.hermes/data/heart-when-ready.json; when all are done it prints nothing and does nothing.
"""
import json, os, urllib.parse, urllib.request

WANT = ["A Good Girl's Guide to Murder", "Poker Face", "Elementary"]
STATE = os.path.expanduser("~/.hermes/data/heart-when-ready.json")
env = dict(l.split("=", 1) for l in open(os.path.expanduser("~/.hermes/.env")).read().splitlines() if "=" in l and not l.startswith("#"))
H = {"Authorization": 'MediaBrowser Token="%s"' % env["JELLYFIN_API_KEY"]}
B = "http://localhost:8096"


def jf(method, path):
    r = urllib.request.Request(B + path, headers=H, method=method)
    with urllib.request.urlopen(r, timeout=20) as x:
        t = x.read()
        return json.loads(t) if t else None


done = set(json.load(open(STATE))) if os.path.exists(STATE) else set()
todo = [t for t in WANT if t not in done]
if not todo:
    raise SystemExit(0)
uid = [u["Id"] for u in jf("GET", "/Users") if u["Name"] == "newteh"][0]
msgs = []
for title in todo:
    q = urllib.parse.quote(title)
    items = jf("GET", "/Users/%s/Items?Recursive=true&IncludeItemTypes=Series&SearchTerm=%s&Fields=RecursiveItemCount" % (uid, q))["Items"]
    hit = [i for i in items if i["Name"].split(" (")[0].lower() == title.lower() and (i.get("RecursiveItemCount") or 0) >= 1]
    if not hit:
        continue
    jf("POST", "/Users/%s/FavoriteItems/%s" % (uid, hit[0]["Id"]))
    done.add(title)
    msgs.append("%s is in Jellyfin (%d episodes so far) and is now on your Favourites." % (hit[0]["Name"], hit[0]["RecursiveItemCount"]))
json.dump(sorted(done), open(STATE, "w"))
print("\n".join(msgs))
