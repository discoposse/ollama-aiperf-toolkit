#!/usr/bin/env python3
"""Export AIPerf trace replay data for elastic trace viewers (2D + 3D).

Reads profile_export.jsonl from a completed aiperf profile run and writes a
JSON layout file inspired by elastic-streets: node positions "breathe" as
latency and throughput stress change over the replay timeline.

Usage:
  python export_trace_layout.py /path/to/artifact_dir -o trace_layout.json
  python export_trace_layout.py /path/to/artifact_dir --dimensions 3d
"""

from __future__ import annotations

import argparse
import json
import math
from collections import defaultdict
from pathlib import Path
from typing import Any


def _metric_value(raw: Any) -> float | None:
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        return float(raw)
    if isinstance(raw, dict) and "value" in raw:
        return float(raw["value"])
    if isinstance(raw, list) and raw:
        nums = [float(x) for x in raw if isinstance(x, (int, float))]
        return sum(nums) / len(nums) if nums else None
    return None


def _load_requests(jsonl_path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for line in jsonl_path.read_text().splitlines():
        line = line.strip()
        if not line:
            continue
        record = json.loads(line)
        meta = record.get("metadata") or {}
        metrics = record.get("metrics") or {}
        start_ns = meta.get("request_start_ns")
        end_ns = meta.get("request_end_ns")
        if start_ns is None or end_ns is None:
            continue

        latency_ms = _metric_value(metrics.get("request_latency"))
        if latency_ms is None:
            latency_ms = (end_ns - start_ns) / 1e6

        ttft_ms = _metric_value(metrics.get("time_to_first_token"))
        itl_ms = _metric_value(metrics.get("inter_token_latency"))
        ttfot_ms = _metric_value(metrics.get("time_to_first_output_token"))
        prefill_tput = _metric_value(metrics.get("prefill_throughput_per_user"))
        decode_tput = _metric_value(metrics.get("output_token_throughput_per_user"))

        rows.append(
            {
                "conversation_id": meta.get("conversation_id", "unknown"),
                "turn_index": int(meta.get("turn_index", 0)),
                "agent_depth": int(meta.get("agent_depth", 0)),
                "session_num": int(meta.get("session_num", 0)),
                "start_ns": int(start_ns),
                "end_ns": int(end_ns),
                "isl": _metric_value(metrics.get("input_sequence_length")) or 0.0,
                "osl": _metric_value(metrics.get("output_sequence_length")) or 0.0,
                "latency_ms": float(latency_ms),
                "ttft_ms": ttft_ms,
                "itl_ms": itl_ms,
                "ttfot_ms": ttfot_ms,
                "reasoning_tokens": _metric_value(metrics.get("reasoning_token_count")) or 0.0,
                "prefill_tput": prefill_tput,
                "decode_tput": decode_tput,
                "throughput": _metric_value(metrics.get("e2e_output_token_throughput")),
                "http_waiting_ms": _metric_value(metrics.get("http_req_waiting")),
            }
        )
    rows.sort(key=lambda r: (r["start_ns"], r["turn_index"], r["agent_depth"]))
    return rows


def _lane_key(row: dict[str, Any]) -> str:
    return f"{row['conversation_id']}::d{row['agent_depth']}"


def _build_edges(requests: list[dict[str, Any]]) -> list[dict[str, Any]]:
    edges: list[dict[str, Any]] = []
    by_conv: dict[str, list[tuple[int, int]]] = defaultdict(list)
    for idx, row in enumerate(requests):
        by_conv[row["conversation_id"]].append((row["turn_index"], idx))

    for conv_id, turns in by_conv.items():
        turns.sort(key=lambda t: t[0])
        for (_, prev_idx), (_, next_idx) in zip(turns, turns[1:]):
            edges.append({"u": prev_idx, "v": next_idx, "type": "turn", "conversation_id": conv_id})

    depths = sorted({r["agent_depth"] for r in requests})
    if len(depths) > 1:
        shallow = [i for i, r in enumerate(requests) if r["agent_depth"] == min(depths)]
        deep = [i for i, r in enumerate(requests) if r["agent_depth"] > min(depths)]
        for child_idx in deep:
            child = requests[child_idx]
            parent_candidates = [
                i
                for i in shallow
                if requests[i]["conversation_id"] != child["conversation_id"]
                and requests[i]["start_ns"] <= child["start_ns"] <= requests[i]["end_ns"] + int(5e9)
            ]
            if parent_candidates:
                parent_idx = min(
                    parent_candidates, key=lambda i: child["start_ns"] - requests[i]["start_ns"]
                )
                edges.append(
                    {
                        "u": parent_idx,
                        "v": child_idx,
                        "type": "spawn",
                        "conversation_id": child["conversation_id"],
                    }
                )

    # Concurrent overlap edges: requests active together get weak coupling.
    for i, a in enumerate(requests):
        for j in range(i + 1, len(requests)):
            b = requests[j]
            overlap_start = max(a["start_s"], b["start_s"])
            overlap_end = min(a["end_s"], b["end_s"])
            if overlap_end > overlap_start:
                edges.append({"u": i, "v": j, "type": "concurrent", "overlap_s": overlap_end - overlap_start})
    return edges


def _window_centers(duration_s: float, step_s: float) -> list[float]:
    if duration_s <= 0:
        return [0.0]
    centers: list[float] = []
    t = 0.0
    while t <= duration_s + 1e-6:
        centers.append(t)
        t += step_s
    return centers


def _log_stress(value: float, baseline: float) -> float:
    ratio = max(1.0, value / max(baseline, 1e-6))
    return 1.0 + math.log10(ratio)


def _normalize(values: list[float]) -> list[float]:
    if not values:
        return []
    lo, hi = min(values), max(values)
    span = max(hi - lo, 1e-6)
    return [(v - lo) / span for v in values]


def _positions_for_window(
    requests: list[dict[str, Any]],
    lanes: dict[str, int],
    t_s: float,
    baselines: dict[str, float],
    duration_s: float,
    *,
    dimensions: str,
) -> dict[str, Any]:
    n = len(requests)
    n_lanes = max(len(lanes), 1)
    max_isl = max((r["isl"] for r in requests), default=1.0)

    positions: list[list[float]] = []
    stress_latency: list[float] = []
    stress_ttft: list[float] = []
    stress_itl: list[float] = []
    stress_prefill: list[float] = []
    active_stress: list[float] = []

    for row in requests:
        start_s = row["start_s"]
        end_s = row["end_s"]
        lane = lanes[_lane_key(row)]

        lat_ratio = max(0.25, row["latency_ms"] / baselines["latency_ms"])
        ttft_ratio = (
            max(0.25, row["ttft_ms"] / baselines["ttft_ms"])
            if row["ttft_ms"] is not None
            else lat_ratio
        )
        itl_ratio = (
            max(0.25, row["itl_ms"] / baselines["itl_ms"])
            if row["itl_ms"] is not None
            else 1.0
        )
        prefill_ratio = (
            max(0.25, baselines["prefill_tput"] / row["prefill_tput"])
            if row["prefill_tput"] and baselines.get("prefill_tput")
            else 1.0
        )

        layout_stress = _log_stress(row["latency_ms"], baselines["latency_ms"])
        in_flight = start_s <= t_s <= end_s
        completed_before = t_s >= end_s
        pending = t_s < start_s

        if in_flight:
            active_stress.append(layout_stress)

        time_x = start_s / max(duration_s, 1.0)
        if pending:
            time_x -= 0.015
        elif completed_before:
            time_x += 0.01 * min(layout_stress - 1.0, 1.2)

        lane_y = (lane + 0.5) / n_lanes
        if dimensions == "3d":
            lane_y = (lane / max(n_lanes - 1, 1)) * 2.0 - 1.0

        isl_z = math.log10(max(row["isl"], 1.0)) / max(math.log10(max(max_isl, 1.0)), 1.0)
        reasoning_z = (
            math.log10(max(row["reasoning_tokens"], 1.0)) / 4.0 if row["reasoning_tokens"] else 0.0
        )

        elastic = 0.0
        if in_flight:
            elastic = 0.08 * (layout_stress - 1.0)
        elif completed_before:
            elastic = 0.04 * (layout_stress - 1.0)

        if dimensions == "3d":
            # X=schedule, Y=lane, Z=context+reasoning stack; TTFT lifts active nodes.
            ttft_lift = 0.0
            if row["ttft_ms"] is not None and in_flight:
                phase = (t_s - start_s) / max((row["ttft_ms"] / 1000.0), 1e-3)
                ttft_lift = 0.15 * min(max(phase, 0.0), 1.0)
            pos = [
                (time_x + elastic) * 2.0 - 1.0,
                lane_y + elastic * 0.35,
                isl_z + reasoning_z * 0.35 + ttft_lift,
            ]
        else:
            pos = [time_x + elastic, lane_y + isl_z * 0.12]

        positions.append(pos)
        stress_latency.append(lat_ratio)
        stress_ttft.append(ttft_ratio)
        stress_itl.append(itl_ratio)
        stress_prefill.append(prefill_ratio)

    breath = 1.0 + 0.28 * ((sum(active_stress) / len(active_stress)) - 1.0) if active_stress else 1.0
    active = sum(1 for r in requests if r["start_s"] <= t_s <= r["end_s"])

    if n:
        dims = len(positions[0])
        center = [sum(p[d] for p in positions) / n for d in range(dims)]
        for pos in positions:
            for d in range(dims):
                pos[d] = center[d] + (pos[d] - center[d]) * breath

    return {
        "positions": positions,
        "stress": stress_latency,
        "stress_ttft": stress_ttft,
        "stress_itl": stress_itl,
        "stress_prefill": stress_prefill,
        "breath": breath,
        "active_requests": active,
    }


def export_layout(
    artifact_dir: Path,
    window_step_s: float = 3.0,
    *,
    dimensions: str = "3d",
) -> dict[str, Any]:
    jsonl_path = artifact_dir / "profile_export.jsonl"
    if not jsonl_path.exists():
        raise FileNotFoundError(f"Missing {jsonl_path}")

    requests = _load_requests(jsonl_path)
    if not requests:
        raise ValueError(f"No request records found in {jsonl_path}")

    t0_ns = min(r["start_ns"] for r in requests)
    t1_ns = max(r["end_ns"] for r in requests)
    duration_s = max((t1_ns - t0_ns) / 1e9, 1e-6)

    lane_keys = sorted(
        {_lane_key(r) for r in requests},
        key=lambda k: (k.split("::d")[0], int(k.split("::d")[1])),
    )
    lanes = {key: idx for idx, key in enumerate(lane_keys)}

    baselines = {
        "latency_ms": max(min(r["latency_ms"] for r in requests), 1.0),
        "ttft_ms": max(
            min((r["ttft_ms"] for r in requests if r["ttft_ms"] is not None), default=1.0),
            1.0,
        ),
        "itl_ms": max(
            min((r["itl_ms"] for r in requests if r["itl_ms"] is not None), default=1.0),
            1.0,
        ),
        "prefill_tput": max(
            (r["prefill_tput"] for r in requests if r["prefill_tput"]),
            default=1.0,
        ),
    }

    for idx, row in enumerate(requests):
        row["id"] = idx
        row["start_s"] = (row["start_ns"] - t0_ns) / 1e9
        row["end_s"] = (row["end_ns"] - t0_ns) / 1e9
        row["lane"] = lanes[_lane_key(row)]
        if row["ttft_ms"] is not None:
            row["prefill_end_s"] = row["start_s"] + row["ttft_ms"] / 1000.0
        else:
            row["prefill_end_s"] = row["start_s"]
        if row["ttfot_ms"] is not None:
            row["reasoning_end_s"] = row["start_s"] + row["ttfot_ms"] / 1000.0
        else:
            row["reasoning_end_s"] = row["prefill_end_s"]

    edges = _build_edges(requests)
    windows: list[dict[str, Any]] = []
    for t_s in _window_centers(duration_s, window_step_s):
        frame = _positions_for_window(
            requests, lanes, t_s, baselines, duration_s, dimensions=dimensions
        )
        windows.append({"t_s": round(t_s, 3), **frame})

    coords = [c for w in windows for p in w["positions"] for c in p]
    pad = 0.15
    extent = [min(coords) - pad, max(coords) + pad] if dimensions == "3d" else None
    if dimensions == "3d":
        xs = [p[0] for w in windows for p in w["positions"]]
        ys = [p[1] for w in windows for p in w["positions"]]
        zs = [p[2] for w in windows for p in w["positions"]]
        extent = [min(xs) - pad, max(xs) + pad, min(ys) - pad, max(ys) + pad, min(zs) - pad, max(zs) + pad]

    public_requests = []
    for r in requests:
        public_requests.append(
            {
                "id": r["id"],
                "conversation_id": r["conversation_id"][:12],
                "turn_index": r["turn_index"],
                "agent_depth": r["agent_depth"],
                "lane": r["lane"],
                "start_s": round(r["start_s"], 3),
                "end_s": round(r["end_s"], 3),
                "prefill_end_s": round(r["prefill_end_s"], 3),
                "reasoning_end_s": round(r["reasoning_end_s"], 3),
                "isl": round(r["isl"]),
                "osl": round(r["osl"]),
                "reasoning_tokens": round(r["reasoning_tokens"]),
                "latency_ms": round(r["latency_ms"], 2),
                "ttft_ms": None if r["ttft_ms"] is None else round(r["ttft_ms"], 2),
                "itl_ms": None if r["itl_ms"] is None else round(r["itl_ms"], 3),
                "ttfot_ms": None if r["ttfot_ms"] is None else round(r["ttfot_ms"], 2),
                "prefill_tput": None if r["prefill_tput"] is None else round(r["prefill_tput"], 2),
                "decode_tput": None if r["decode_tput"] is None else round(r["decode_tput"], 2),
                "throughput": None if r["throughput"] is None else round(r["throughput"], 3),
            }
        )

    metric_availability = {
        "time_to_first_token": sum(1 for r in requests if r["ttft_ms"] is not None),
        "inter_token_latency": sum(1 for r in requests if r["itl_ms"] is not None),
        "prefill_throughput": sum(1 for r in requests if r["prefill_tput"] is not None),
        "reasoning_tokens": sum(1 for r in requests if r["reasoning_tokens"] > 0),
    }

    return {
        "meta": {
            "mode": f"trace-replay-elastic-{dimensions}",
            "artifact_dir": str(artifact_dir),
            "title": artifact_dir.name,
            "duration_s": round(duration_s, 3),
            "n_requests": len(requests),
            "n_lanes": len(lanes),
            "n_edges": len(edges),
            "baselines": {k: round(v, 4) for k, v in baselines.items()},
            "metric_availability": metric_availability,
            "window_step_s": window_step_s,
            "extent": extent,
            "color_modes": ["latency", "ttft", "itl", "prefill", "throughput"],
            "axis_labels": {
                "x": "trace schedule time",
                "y": "conversation lane",
                "z": "context depth + reasoning lift",
            },
        },
        "requests": public_requests,
        "edges": edges,
        "windows": [
            {
                "t_s": w["t_s"],
                "breath": round(w["breath"], 4),
                "active_requests": w["active_requests"],
                "positions": w["positions"],
                "stress": [round(s, 4) for s in w["stress"]],
                "stress_ttft": [round(s, 4) for s in w["stress_ttft"]],
                "stress_itl": [round(s, 4) for s in w["stress_itl"]],
                "stress_prefill": [round(s, 4) for s in w["stress_prefill"]],
            }
            for w in windows
        ],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact_dir", type=Path, help="AIPerf artifact directory")
    parser.add_argument("-o", "--output", type=Path, default=None)
    parser.add_argument("--window-step", type=float, default=3.0)
    parser.add_argument(
        "--dimensions",
        choices=["2d", "3d"],
        default="3d",
        help="Layout dimensionality (default: 3d)",
    )
    args = parser.parse_args()

    layout = export_layout(
        args.artifact_dir.resolve(),
        window_step_s=args.window_step,
        dimensions=args.dimensions,
    )
    out_path = args.output or (args.artifact_dir / "trace_elastic_layout.json")
    out_path.write_text(json.dumps(layout, indent=2))
    print(f"Wrote {out_path}")
    print(
        f"  mode={layout['meta']['mode']}, "
        f"{layout['meta']['n_requests']} requests, "
        f"{layout['meta']['n_lanes']} lanes, "
        f"{len(layout['windows'])} windows, "
        f"{layout['meta']['duration_s']:.1f}s replay"
    )
    avail = layout["meta"]["metric_availability"]
    print(f"  metrics: TTFT={avail['time_to_first_token']}, ITL={avail['inter_token_latency']}, "
          f"prefill={avail['prefill_throughput']}, reasoning={avail['reasoning_tokens']}")


if __name__ == "__main__":
    main()