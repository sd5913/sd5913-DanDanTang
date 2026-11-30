"""Stream rendered-frame evidence into phase summaries and 100 ms sliding windows."""
import argparse
import csv
import json
from collections import Counter, deque
from itertools import groupby
from math import ceil


def percentile(histogram, sample_count, p):
    target = max(1, ceil(p * sample_count))
    seen = 0
    for duration, count in sorted(histogram.items()):
        seen += count
        if seen >= target:
            return duration / 1000
    return None


def summarize(rows):
    first = previous = start = None
    frames, windows, below = 0, 0, 0
    lowest = None
    recent = deque()
    durations = Counter()
    spikes = []
    min_nodes = max_nodes = min_memory = max_memory = None
    max_entities = 0
    for row in rows:
        now = int(row["time_us"])
        if first is None:
            first = start = now
        while now >= start + 1000000:
            count = len(recent)
            lowest = count if lowest is None else min(lowest, count)
            windows += 1
            below += count < 60
            start += 100000
            while recent and recent[0] < start:
                recent.popleft()
        recent.append(now)
        if previous is not None:
            delta = now - previous
            durations[delta] += 1
            if delta > 16670:
                spike = {"timestamp_us": now, "duration_ms": delta/1000}
                for key in ("simulation_us", "live_entities", "nav_us", "combat_us", "render_cpu_us",
                            "render_gpu_us", "engine_physics_us", "draw_calls", "simulation_tick", "observer_us", "hud_us"):
                    if key in row:
                        spike[key] = int(row[key])
                spikes.append(spike)
        max_entities = max(max_entities, int(row["live_entities"]))
        nodes, memory = int(row["nodes"]), float(row["engine_static_mb"])
        min_nodes = nodes if min_nodes is None else min(min_nodes, nodes)
        max_nodes = nodes if max_nodes is None else max(max_nodes, nodes)
        min_memory = memory if min_memory is None else min(min_memory, memory)
        max_memory = memory if max_memory is None else max(max_memory, memory)
        frames += 1
        previous = now
    if frames < 2:
        return {"frames": frames}
    return {
        "frames": frames, "seconds": (previous-first)/1e6,
        "p50_ms": percentile(durations, frames-1, .50),
        "p95_ms": percentile(durations, frames-1, .95),
        "p99_ms": percentile(durations, frames-1, .99),
        "max_ms": max(durations)/1000, "minimum_one_second_fps": lowest,
        "one_second_windows": windows, "windows_below_60": below,
        "peak_entities": max_entities, "min_nodes": min_nodes, "max_nodes": max_nodes,
        "min_engine_static_mb": min_memory, "max_engine_static_mb": max_memory,
        "spikes_over_16_67ms": spikes,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("csv")
    parser.add_argument("output")
    args = parser.parse_args()
    with open(args.csv, encoding="utf-8-sig", newline="") as src:
        rows = csv.DictReader(src)
        result = [{"field": active == "1", **summarize(group)}
                  for active, group in groupby(rows, lambda row: row["field"])]
    with open(args.output, "w", encoding="utf-8") as out:
        json.dump(result, out, indent=2)
