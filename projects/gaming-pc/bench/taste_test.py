#!/usr/bin/env python3
"""Test A: can a local model predict Alan's TV ratings from the rest of his taste data?

  python3 -I taste_test.py build              # writes taste-prompt.txt + taste-truth.json (labels, do not read before predicting)
  python3 -I taste_test.py run ollama qwen3:30b [think]   |   run strata
  python3 -I taste_test.py score taste-pred-<label>.json  # score a predictions file

Method: hold out ~22 rated shows (never mentioned in the media-recommendations skill, to limit leakage from earlier chats),
give the model every other rating (+ notes) and the held-out titles, ask for loved/ok/disliked for each.
Baselines: always-"loved" (the majority class), and a blind answer from Claude on the same prompt.
Needs the tunnel (ssh -N -L 8080:127.0.0.1:8080 -L 11434:127.0.0.1:11434 gamepc) for the model runs.
"""
import json, os, random, re, sqlite3, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DB = os.path.expanduser("~/.hermes/data/tv-taste.db")
SKILL = os.path.expanduser("~/.hermes/skills/devops/media-recommendations/SKILL.md")
RATINGS = ["loved", "ok", "disliked"]


def rows():
    c = sqlite3.connect("file:%s?mode=ro" % DB, uri=True)
    return c.execute("select title, year, genres, rating, note, overview from series where rating in ('loved','ok','disliked')").fetchall()


def build():
    skill = open(SKILL).read().lower()
    data = rows()
    cand = [r for r in data if r[0].lower() not in skill and re.sub(r"\s*\(.*?\)", "", r[0]).lower() not in skill]
    rnd = random.Random(2026)
    by = {k: [r for r in cand if r[3] == k] for k in RATINGS}
    by["disliked"] = [r for r in data if r[3] == "disliked"]   # only 5 exist and most were discussed before: allow them (noted in results)
    def pick(k, n):
        out, seen = [], set()
        pool = by[k][:]; rnd.shuffle(pool)
        for r in pool:
            fam = " ".join(re.sub(r"[^a-z0-9 ]", "", r[0].lower()).split()[:2])
            if fam in seen: continue
            seen.add(fam); out.append(r)
            if len(out) == n: break
        return out
    held = pick("loved", 12) + pick("ok", 6) + pick("disliked", 3)
    rnd.shuffle(held)
    held_titles = {r[0] for r in held}
    train = [r for r in data if r[0] not in held_titles]
    lines = []
    for t, y, g, rt, n, o in sorted(train, key=lambda r: (RATINGS.index(r[3]), r[0])):
        lines.append("- %s (%s) [%s] -> %s%s" % (t, y, g or "?", rt.upper(), (": " + n) if n else ""))
    q = []
    for i, (t, y, g, rt, n, o) in enumerate(held, 1):
        q.append("%d. %s (%s) [%s] %s" % (i, t, y, g or "?", (o or "")[:200].replace("\n", " ")))
    prompt = ("You are a TV recommender for one viewer. Below are shows he has already rated (LOVED / OK / DISLIKED), some with his own notes. "
              "Notes carry the real reasons, so use them. 'OK' means lukewarm.\n\nHIS RATINGS:\n" + "\n".join(lines) +
              "\n\nPredict how he would rate each of these shows he has NOT rated here. Use only loved, ok or disliked.\n\n" + "\n".join(q) +
              '\n\nAnswer with ONLY a JSON list, one object per show, in the same order: [{"n": 1, "title": "...", "rating": "loved|ok|disliked", "reason": "one short sentence"}, ...]')
    open(os.path.join(HERE, "taste-prompt.txt"), "w").write(prompt)
    json.dump({str(i): {"title": r[0], "rating": r[3]} for i, r in enumerate(held, 1)}, open(os.path.join(HERE, "taste-truth.json"), "w"))
    print("built: %d train ratings, %d held out (%s), prompt %d chars" % (len(train), len(held), {k: sum(1 for r in held if r[3] == k) for k in RATINGS}, len(prompt)))


def ask(kind, model, think):
    prompt = open(os.path.join(HERE, "taste-prompt.txt")).read()
    if kind == "strata":
        url = "http://127.0.0.1:8080/v1/chat/completions"
        body = {"model": "qwen", "messages": [{"role": "user", "content": prompt}], "max_tokens": 6000, "temperature": 0.2,
                "chat_template_kwargs": {"enable_thinking": bool(think)}}
    else:
        url = "http://127.0.0.1:11434/api/chat"
        body = {"model": model, "messages": [{"role": "user", "content": prompt}], "stream": False,
                "options": {"temperature": 0.2, "num_predict": 12000, "num_ctx": 16384}}
        if not think: body["think"] = False
    t = time.time()
    r = json.load(urllib.request.urlopen(urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"}), timeout=3600))
    text = (r["choices"][0]["message"]["content"] if kind == "strata" else r["message"]["content"]).split("</think>")[-1]
    return text, time.time() - t


def parse(text):
    m = re.search(r"\[.*\]", text, re.S)
    out = {}
    for o in json.loads(m.group(0)):
        out[str(o["n"])] = str(o["rating"]).strip().lower()
    return out


def score(pred, label, exclude=()):
    truth = json.load(open(os.path.join(HERE, "taste-truth.json")))
    truth = {k: v for k, v in truth.items() if int(k) not in set(exclude)}
    n = len(truth); ok = sum(pred.get(k) == v["rating"] for k, v in truth.items())
    per = {}
    for cls in RATINGS:
        tot = [k for k, v in truth.items() if v["rating"] == cls]
        per[cls] = "%d/%d" % (sum(pred.get(k) == cls for k in tot), len(tot))
    bal = sum(sum(pred.get(k) == cls for k, v in truth.items() if v["rating"] == cls) / max(1, sum(v["rating"] == cls for v in truth.values())) for cls in RATINGS) / 3
    positive = sum((pred.get(k) == "loved") == (v["rating"] == "loved") for k, v in truth.items())
    miss = [(truth[k]["title"], truth[k]["rating"], pred.get(k)) for k in truth if pred.get(k) != truth[k]["rating"]]
    print("%-22s exact %2d/%d (%.0f%%) | loved-vs-not %2d/%d | balanced acc %.2f | per class %s" % (label, ok, n, 100 * ok / n, positive, n, bal, per))
    return miss


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "build": build()
    elif cmd == "run":
        kind = sys.argv[2]; model = sys.argv[3] if kind == "ollama" else "qwen"
        think = "think" in sys.argv[3:]
        label = (kind if kind == "strata" else model.replace(":", "_")) + ("-think" if think else "")
        text, dt = ask(kind, model, think)
        try: pred = parse(text)
        except Exception as e: print("PARSE FAIL", e, text[:300]); sys.exit(1)
        json.dump({"label": label, "seconds": round(dt), "pred": pred, "raw": text[:6000]}, open(os.path.join(HERE, "taste-pred-%s.json" % label), "w"), indent=1)
        print("%s done in %ds" % (label, dt)); score(pred, label)
    elif cmd == "score":
        d = json.load(open(sys.argv[2])); miss = score(d["pred"], d.get("label", sys.argv[2]))
        for m in miss: print("   miss: %s (truth %s, predicted %s)" % m)
    elif cmd == "compare":   # every prediction file, on all items and on the clean subset (items Claude did not already know)
        import glob
        leaked = json.load(open(os.path.join(HERE, "taste-pred-claude-blind.json")))["leaked"]
        truth = json.load(open(os.path.join(HERE, "taste-truth.json")))
        score({k: "loved" for k in truth}, "always-loved (all 21)"); score({k: "loved" for k in truth}, "always-loved (clean 12)", leaked)
        for f in sorted(glob.glob(os.path.join(HERE, "taste-pred-*.json"))):
            d = json.load(open(f)); score(d["pred"], d["label"] + " (all 21)"); score(d["pred"], d["label"] + " (clean 12)", leaked)
    elif cmd == "baseline":
        truth = json.load(open(os.path.join(HERE, "taste-truth.json"))); score({k: "loved" for k in truth}, "always-loved baseline")
