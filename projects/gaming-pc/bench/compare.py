#!/usr/bin/env python3
"""Small answer-quality comparison for local models on the gaming PC.

Usage (server): ssh -N -L 8080:127.0.0.1:8080 -L 11434:127.0.0.1:11434 gamepc &
  python3 -I compare.py strata            # whatever Strata is serving on :8080
  python3 -I compare.py ollama qwen3:30b  # a model on Ollama's :11434 (think:false)
  python3 -I compare.py ollama qwen3:30b think   # same, but let it think (the 30b tag ignores think:false)
Ten tasks with automatic checks (temperature 0, thinking off). Results: results-<label>.json next to this file.
Honest limits: ten tasks, one run each, easy-to-moderate difficulty; it separates "clearly broken" from "fine", not
fine-grained quality.
"""
import json, os, re, subprocess, sys, tempfile, textwrap, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))


THINK = len(sys.argv) > 3 and sys.argv[3] == "think"   # let a thinking model reason (bigger token budget)


def chat(kind, model, prompt, max_tokens=700):
    if THINK: max_tokens = max(max_tokens, 4000)
    if kind == "strata":
        url = "http://127.0.0.1:8080/v1/chat/completions"
        body = {"model": "qwen", "messages": [{"role": "user", "content": prompt}], "max_tokens": max_tokens,
                "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}}
    else:
        url = "http://127.0.0.1:11434/api/chat"
        body = {"model": model, "messages": [{"role": "user", "content": prompt}], "stream": False,
                "options": {"temperature": 0, "num_predict": max_tokens, "num_ctx": 8192}}
    if kind != "strata" and not THINK: body["think"] = False
    t = time.time()
    r = json.load(urllib.request.urlopen(urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"}), timeout=900))
    dt = time.time() - t
    if kind == "strata":
        return r["choices"][0]["message"]["content"].split("</think>")[-1].strip(), r["usage"]["completion_tokens"], dt
    return r["message"]["content"].split("</think>")[-1].strip(), r.get("eval_count", 0), dt


def code_of(text):
    m = re.findall(r"```(?:python)?\n(.*?)```", text, re.S)
    return m[0] if m else text


def run_py(code, tests):
    with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False, dir=tempfile.gettempdir()) as f:
        f.write(code + "\n\n" + textwrap.dedent(tests)); p = f.name
    try:
        r = subprocess.run([sys.executable, "-I", p], capture_output=True, text=True, timeout=20)
        return r.returncode == 0, (r.stderr or r.stdout)[-200:]
    except subprocess.TimeoutExpired:
        return False, "timeout"
    finally:
        os.unlink(p)


FILLER = " ".join("The committee reviewed item %d and noted that the quarterly figures were consistent with earlier estimates." % i for i in range(1, 140))
NEEDLE_TEXT = FILLER[: len(FILLER) // 2] + " The vault code is 7391-QX. " + FILLER[len(FILLER) // 2:]

TASKS = []
def task(name, prompt, check, max_tokens=700): TASKS.append((name, prompt, check, max_tokens))

task("logic", "Alice, Bob and Carol each own exactly one pet: a cat, a dog or a fish. Alice does not own the dog. Bob does not own the cat. Carol owns the fish. Who owns the dog? Answer with just the name.",
     lambda t: ("bob" in t.strip().splitlines()[-1].lower() and "alice" not in t.strip().splitlines()[-1].lower(), t.strip().splitlines()[-1][:60]))
task("arithmetic", "A train leaves at 09:15 and must cover 210 km at a constant 84 km/h, with one 12-minute stop. What time does it arrive? Give the time as HH:MM on the last line.",
     lambda t: ("11:57" in t, t.strip().splitlines()[-1][:60]), 500)
task("code_parse", "Write a Python function parse_duration(s) that converts strings like '1h30m', '45s', '2h', '1d2h3m4s' into total seconds (d=86400, h=3600, m=60, s=1). Return only the code in one python block.",
     lambda t: run_py(code_of(t), """
        assert parse_duration('1h30m') == 5400
        assert parse_duration('45s') == 45
        assert parse_duration('2h') == 7200
        assert parse_duration('1d2h3m4s') == 93784
        assert parse_duration('0s') == 0
     """))
task("code_fix", "This binary search has a bug. Return the corrected function only, in one python block.\n\n```python\ndef bsearch(a, x):\n    lo, hi = 0, len(a) - 1\n    while lo < hi:\n        mid = (lo + hi) // 2\n        if a[mid] == x: return mid\n        if a[mid] < x: lo = mid\n        else: hi = mid\n    return -1\n```",
     lambda t: run_py(code_of(t), """
        a = [1, 3, 5, 7, 9, 11]
        assert [bsearch(a, v) for v in a] == [0, 1, 2, 3, 4, 5]
        assert bsearch(a, 4) == -1 and bsearch([], 1) == -1 and bsearch([2], 2) == 0
     """))
task("json_extract", "Extract data from this text and output ONLY a JSON object with keys customer (string), items (list of {name, qty}), total_gbp (number), delivery_date (YYYY-MM-DD).\n\nText: 'Order from Priya Nair: 3 x oak shelf brackets and 12 x brass screws (box). Total comes to \u00a345.50, to be delivered on 4 December 2026.'",
     lambda t: (lambda d: (d.get("customer") == "Priya Nair" and d.get("total_gbp") == 45.5 and d.get("delivery_date") == "2026-12-04" and len(d.get("items", [])) == 2, str(d)[:100]))(json.loads(re.search(r"\{.*\}", t, re.S).group(0))) if re.search(r"\{.*\}", t, re.S) else (False, "no json"))
def _tea(t):
    lines = [l for l in t.strip().splitlines() if l.strip()]
    ok = len(lines) == 3 and all(l.startswith("- ") and len(l[2:].split()) <= 8 and "z" not in l.lower() for l in lines)
    return ok, " | ".join(lines)[:120]
task("instructions", "Write exactly 3 bullet points about tea. Each bullet must start with '- ', be 8 words or fewer, and contain no letter 'z'. Output nothing else.", _tea, 200)
def _sum(t):
    s = t.strip(); words = len(s.split())
    return (words <= 25 and s.count(".") <= 1 and "14" in s, "%d words: %s" % (words, s[:100]))
task("summary", "Summarise in ONE sentence of at most 25 words, keeping the key number: 'The boiler is switched on whenever the living room or bedroom radiator valve is calling for heat between 06:00 and 23:00. The hallway and kitchen valves only count if their room falls below 14 degrees. At night only those floors apply, and the bedroom floor is 16 degrees.'",
     _sum, 150)
task("knowledge", "Two quick questions. 1) What is the chemical symbol for tungsten? 2) Who wrote the novel Middlemarch? Answer in one line.",
     lambda t: (bool(re.search(r"\bW\b", t)) and "eliot" in t.lower(), t.strip()[:100]), 100)
task("needle_3k", NEEDLE_TEXT + "\n\nWhat is the vault code mentioned in the text above? Answer with the code only.",
     lambda t: ("7391-QX" in t, t.strip()[:60]), 60)
def _table(t):
    rows = [l for l in t.splitlines() if l.strip().startswith("|") and "---" not in l]
    names = [re.sub(r"[|*\s]+", " ", r).split()[0].lower() for r in rows[1:] if r.strip("| ")]
    return names == ["screws", "brackets", "shelf", "lamp"], str(names)
task("table_sort", "Make a markdown table (columns: Item, Price GBP) sorted by price ascending from: lamp 24.00, screws 3.20, shelf 18.50, brackets 7.75. Output only the table.",
     _table, 250)

if __name__ == "__main__":
    kind = sys.argv[1]; model = sys.argv[2] if len(sys.argv) > 2 else "qwen"
    label = (kind if kind == "strata" else model.replace(":", "_")) + ("-think" if THINK else "")
    res = []; passed = 0
    for name, prompt, check, mt in TASKS:
        try:
            text, ntok, dt = chat(kind, model, prompt, mt)
            ok, note = check(text)
        except Exception as e:
            text, ntok, dt, ok, note = "", 0, 0, False, "ERROR %s" % e
        passed += bool(ok)
        res.append({"task": name, "pass": bool(ok), "note": note, "tokens": ntok, "seconds": round(dt, 1), "answer": text[:600]})
        print("%-13s %s  %5.1fs  %4d tok  %s" % (name, "PASS" if ok else "FAIL", dt, ntok, note[:70]), flush=True)
    print("score %d/%d" % (passed, len(TASKS)))
    json.dump({"model": label, "score": passed, "of": len(TASKS), "results": res}, open(os.path.join(HERE, "results-%s.json" % label), "w"), indent=1)
