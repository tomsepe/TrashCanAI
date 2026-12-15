#!/usr/bin/env python3
"""Benchmark a TrashCanAI router preset: warmup + measured prose/code runs."""
import argparse, json, time, urllib.request

URL = "http://127.0.0.1:8080/v1/completions"
TASKS = {
    "prose": ("Explain in detail how transparent huge pages work in the Linux "
              "kernel and why they can speed up large-memory workloads.", 600),
    "code":  ("Write a Python function that reads a log file, groups lines by "
              "severity, and prints a summary table. Include docstrings.", 600),
}

def run(model, prompt, n):
    body = json.dumps({"model": model, "prompt": prompt, "max_tokens": n,
                       "temperature": 0, "cache_prompt": False}).encode()
    req = urllib.request.Request(URL, data=body,
                                headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=600) as r:
        d = json.load(r)
    wall = time.time() - t0
    t = d.get("timings", {})
    return (t.get("prompt_per_second", 0), t.get("predicted_per_second", 0),
            t.get("prompt_n", 0), d.get("usage", {}).get("completion_tokens", 0), wall)

ap = argparse.ArgumentParser()
ap.add_argument("model")
ap.add_argument("--runs", type=int, default=2)
ap.add_argument("--warmup", type=int, default=1)
a = ap.parse_args()

for name, (prompt, n) in TASKS.items():
    for i in range(a.warmup):
        run(a.model, prompt, 64)
    pps, tgs = [], []
    for i in range(a.runs):
        pp, tg, pn, cn, wall = run(a.model, prompt, n)
        pps.append(pp); tgs.append(tg)
        print(f"{name:6s} run{i+1}  prompt {pp:7.1f} t/s  gen {tg:6.1f} t/s  "
              f"({pn}p/{cn}c in {wall:.1f}s)")
    if pps:
        print(f"{name:6s} AVG   prompt {sum(pps)/len(pps):7.1f} t/s  "
              f"gen {sum(tgs)/len(tgs):6.1f} t/s")
