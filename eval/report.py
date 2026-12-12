#!/usr/bin/env python3
"""Markdown tables from voice-bench summaries: python3 eval/report.py [eval/results/<date>]"""
import glob
import json
import os
import sys

folder = sys.argv[1] if len(sys.argv) > 1 else sorted(glob.glob(os.path.join(os.path.dirname(__file__), "results", "20*")))[-1]
rows = [json.load(open(p)) for p in sorted(glob.glob(os.path.join(folder, "*.summary.json")))]
if not rows:
    sys.exit(f"No summaries in {folder}")
# A later `--limit 1 --out eval/results/coldload` run gives the load time of a model already on disk.
cold = {}
for p in glob.glob(os.path.join(os.path.dirname(os.path.abspath(folder)), "coldload", "*.summary.json")):
    c = json.load(open(p))
    if c["modelWasOnDisk"]:
        cold[c["model"]] = c["firstLoadSeconds"]
sets = sorted({s for r in rows for s in r["sets"]})
print(f"Results in {folder} ({rows[0]['machine']}, {rows[0]['memoryGB']} GB, {rows[0]['os']})\n")
print("| Model | Lang | " + " | ".join(sets) + " | Silence → text |")
print("|---|---|" + "---|" * len(sets) + "---|")
for r in rows:
    def cell(s):
        if s not in r["sets"]:
            return "–"
        x = r["sets"][s]
        return f"{x['wer'] * 100:.1f}" + (f" → {x['cleanWer'] * 100:.1f}" if "cleanWer" in x else "")
    silence = f"{r['silenceWithText']}/{r['silenceClips']}"
    if "silenceWithTextClean" in r:
        silence += f" → {r['silenceWithTextClean']}/{r['silenceClips']}"
    print(f"| {r['model']} | {r['languageMode']} | " + " | ".join(cell(s) for s in sets) + f" | {silence} |")
print("\nWER in %, normalized (case, punctuation, small English numbers); raw → after the clean-up.\n")
buckets = ["03s", "10s", "30s", "90s"]
print("| Model | Size MB | Load s | Peak MB | " + " | ".join(f"{b} p50 / p95" for b in buckets) + " |")
print("|---|---|---|---|" + "---|" * len(buckets))
for r in rows:
    cells = [f"{r['latency'][b]['p50']:.2f} / {r['latency'][b]['p95']:.2f}" if b in r["latency"] else "–" for b in buckets]
    load = r["firstLoadSeconds"] if r["modelWasOnDisk"] else cold.get(r["model"], float("nan"))
    print(f"| {r['model']} | {r['downloadMB']:.0f} | {load:.1f} | {r['peakMemoryMB']:.0f} | " + " | ".join(cells) + " |")
print("\nLoad: model already on disk, fresh process (nan = this run downloaded it). Latency: seconds from the end of"
      " the recording to the text (transcription only, warm model).")
