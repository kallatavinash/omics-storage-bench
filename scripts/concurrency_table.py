#!/usr/bin/env python3
"""Compare runs with different numbers of genomes in flight.

Usage: python3 scripts/concurrency_table.py results/ > results/concurrency.csv
Reads results/<config>_<dataset>x<N>_r<rep>/trace.txt (raw mode). Times are per genome, so a flat
column means the storage kept up as N grew, and a rising one means it did not.
"""
import csv
import re
import sys
from pathlib import Path

GROUPS = {
    "hc_min": "GATK4_HAPLOTYPECALLER",      # CPU-bound: the control, should stay flat
    "markdup_min": "GATK4_MARKDUPLICATES",  # one big read and write stream
    "bqsr_min": "GATK4_BASERECALIBRATOR",   # many readers of one file
}


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return 0.0


def row_for(trace, n):
    tasks = [r for r in csv.DictReader(open(trace), delimiter="\t") if r["status"] in ("COMPLETED", "CACHED")]
    ms = 3.6e6
    wall = (max(num(r["complete"]) for r in tasks) - min(num(r["submit"]) for r in tasks)) / ms
    run = sum(num(r["complete"]) - num(r["start"]) for r in tasks) / ms
    tool = sum(num(r["realtime"]) for r in tasks) / ms
    held = sum((num(r["complete"]) - num(r["start"])) * num(r["cpus"]) for r in tasks) / ms
    out = {
        "genomes": n,
        "tasks": len(tasks),
        "wall_h": round(wall, 2),
        "genomes_per_h": round(n / wall, 2),
        "queue_h_per_genome": round(sum(num(r["start"]) - num(r["submit"]) for r in tasks) / ms / n, 2),
        "staging_h_per_genome": round((run - tool) / n, 2),
        "tool_h_per_genome": round(tool / n, 2),
        "data_path_h_per_genome": round(run / n, 2),
        "avg_vcpus_held": round(held / wall, 1),
        "read_MBps_requested": round(sum(num(r["rchar"]) for r in tasks) / 1e6 / (wall * 3600), 0),
    }
    for col, proc in GROUPS.items():
        t = [num(r["complete"]) - num(r["start"]) for r in tasks if proc in r["name"]]
        out[col] = round(sum(t) / len(t) / 60000, 2) if t else ""
    return out


def main(root):
    w = None
    for t in sorted(Path(root).glob("*/trace.txt")):
        config, dataset, rep = t.parent.name.rsplit("_", 2)
        m = re.fullmatch(r"(wgs\d+x)x(\d+)", dataset)
        if not m:
            continue
        row = {"config": config, "dataset": m[1], "replicate": rep.lstrip("r"), **row_for(t, int(m[2]))}
        if w is None:
            w = csv.DictWriter(sys.stdout, fieldnames=list(row), lineterminator="\n")
            w.writeheader()
        w.writerow(row)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "results")
