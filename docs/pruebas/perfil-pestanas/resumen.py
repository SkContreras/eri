"""Ejecuta python3 resumen.py eri-profile-tabs.zip [directorio_de_salida]."""
import csv
import gzip
import json
import math
import statistics
import sys
import zipfile
from pathlib import Path

COUNTERS = (
    "home.init", "homeController.init", "home.history", "stream.init", "stream.dispose",
    "home.profile", "home.recommend", "library.init", "library.dispose", "library.load",
    "search.init", "search.dispose", "search.lookup", "search.cacheHit", "latest.1",
    "background.paint", "window.resize", "hive.size", "window.move", "hive.move",
)


def p95(values):
    return sorted(values)[math.ceil(.95 * len(values)) - 1]


def timing(frames):
    result = {"frames": len(frames)}
    for phase in ("ui", "raster"):
        values = [f[phase] for f in frames]
        result[phase + "_p50_ms"] = statistics.median(values) / 1000
        result[phase + "_p95_ms"] = p95(values) / 1000
        result[phase + "_over_60hz"] = sum(t * 60 > 1000000 for t in values)
    return result


def analyze(metrics, trace):
    assert metrics["profile"] and len(metrics["samples"]) == 14
    events = trace["traceEvents"]
    marks = {e["name"]: e["ts"] for e in events if e.get("name", "").startswith("ERI.")}
    width = metrics["sourceWidth"]
    changes = []
    pooled = []
    for sample in metrics["samples"]:
        target = sample["target"]
        cycle = sample.get("cycle", 0)
        end = sample["after"]
        before = sample.get("before", {})
        name = target + (f".{cycle}" if cycle else "")
        row = dict(source_px=width, interval=name, cache_bytes=end["cacheBytes"],
                   entries=end["cacheEntries"], live=end["live"], pending=end["pending"],
                   rss_bytes=end["rss"])
        for k in COUNTERS:
            row[k] = end["counts"].get(k, 0) - before.get("counts", {}).get(k, 0)
        if target != "initial":
            label = "ERI." + name
            start = sample.get("start", before["clock"])
            assert abs(marks[label + ".start"] - start) < 5000
            assert abs(marks[label + ".end"] - end["clock"]) < 5000
            frames = sorted((f for f in metrics["frames"]
                             if start <= f["buildStart"] < end["clock"]),
                            key=lambda f: f["buildStart"])
            assert frames, name
            row.update(timing(frames))
            row["first_raster_ms"] = (frames[0]["rasterFinish"] - start) / 1000
            row["end_of_frame_ms"] = sample.get("firstPostFrameUs", 0) / 1000 if cycle else ""
            if cycle:
                pooled.extend(frames)
        changes.append(row)
    print(width, "px |", len(events), "events |", len(marks), "markers |",
          metrics["httpRequests"], "GET |", timing(pooled))
    warm = changes[4:13]
    assert len(warm) == 9 and len(marks) == 26
    first = [r["first_raster_ms"] for r in warm]
    visits = changes[1:13]
    print("Warm median (ms)", statistics.median(first))
    for tab in ("library", "search", "home"):
        values = [r["first_raster_ms"] for r in warm if r["interval"].startswith(tab + ".")]
        print(tab, "median (ms)", statistics.median(values))
    print("Max ImageCache sample (MiB)", max(r["cache_bytes"] for r in visits) / 2**20)
    print("Max RSS sample (MiB)", max(r["rss_bytes"] for r in visits) / 2**20)
    print("Counters", {key: sum(r[key] for r in visits) for key in COUNTERS})
    print("Resizing", {key: changes[-1][key] for key in COUNTERS[-4:]})
    return changes


def main(path, out):
    rows = []
    with zipfile.ZipFile(path) as z:
        for w in [800, 256]:
            data = json.loads(z.read(f"{w}/metrics.json"))
            trace = json.loads(gzip.decompress(z.read(f"{w}/timeline.json.gz")))
            assert data["sourceWidth"] == w
            rows.extend(analyze(data, trace))
    out.mkdir(exist_ok=True, parents=True)
    with (out / "intervalos.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, list(rows[1]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    main(sys.argv[1], Path(sys.argv[2]) if len(sys.argv) > 2 else Path("."))
