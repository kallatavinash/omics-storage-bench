#!/usr/bin/env python3
"""Summarize Nextflow trace files (raw mode) into one CSV row per run.

Usage: python3 scripts/parse_trace.py results/ > results/summary.csv
Expects results/<config>_<dataset>_r<rep>/trace.txt written with trace.raw = true.
"""
import csv
import sys
from pathlib import Path


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return 0.0


def summarize(trace_path):
    rows = list(csv.DictReader(open(trace_path), delimiter="\t"))
    done = [r for r in rows if r.get("status") in ("COMPLETED", "CACHED")]
    submit = min(num(r["submit"]) for r in done)
    complete = max(num(r["complete"]) for r in done)
    duration = sum(num(r["duration"]) for r in done)
    realtime = sum(num(r["realtime"]) for r in done)
    queue = sum(num(r["start"]) - num(r["submit"]) for r in done)
    running = sum(num(r["complete"]) - num(r["start"]) for r in done)
    cpu_hours = sum(num(r["realtime"]) * num(r["cpus"]) for r in done) / 3.6e6
    return {
        "tasks": len(done),
        "failed": sum(r.get("status") == "FAILED" for r in rows),
        "wall_hours": round((complete - submit) / 3.6e6, 3),
        "task_duration_hours": round(duration / 3.6e6, 3),
        "task_realtime_hours": round(realtime / 3.6e6, 3),
        # Share of task time spent outside the process itself (scheduling + staging).
        "overhead_share": round(1 - realtime / duration, 3) if duration else "",
        # Split of the overhead: waiting for a worker vs. copying data in and out around the tool.
        "queue_hours": round(queue / 3.6e6, 3),
        "staging_hours": round((running - realtime) / 3.6e6, 3),
        "queue_share": round(queue / duration, 3) if duration else "",
        "staging_share": round(((running - realtime) / duration), 3) if duration else "",
        "cpu_hours_allocated": round(cpu_hours, 2),
        "read_gb": round(sum(num(r["rchar"]) for r in done) / 1e9, 1),
        "write_gb": round(sum(num(r["wchar"]) for r in done) / 1e9, 1),
    }


def main(root):
    traces = sorted(Path(root).glob("*/trace.txt"))
    w = None
    for t in traces:
        config, dataset, rep = t.parent.name.rsplit("_", 2)
        row = {"config": config, "dataset": dataset, "replicate": rep.lstrip("r"), **summarize(t)}
        if w is None:
            w = csv.DictWriter(sys.stdout, fieldnames=list(row))
            w.writeheader()
        w.writerow(row)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "results")
