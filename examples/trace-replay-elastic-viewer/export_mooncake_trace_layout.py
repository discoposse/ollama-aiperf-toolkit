#!/usr/bin/env python3
"""Export Mooncake / RAGPulse trace JSONL for the elastic 3D trace viewer.

Reads Mooncake toolagent traces and RAGPulse RAG workload traces directly
(no AIPerf run required).
Estimates per-request service time from input/output lengths, builds a 3D
layout where pairwise distance breathes with latency stress, and encodes bubble
size from request token count.

Usage:
  python export_mooncake_trace_layout.py /path/to/trace.jsonl -o layout.json
  python export_mooncake_trace_layout.py trace.jsonl --profile artifacts/run/
"""

from __future__ import annotations

import argparse
import csv
import json
import math
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


DEFAULT_PREFILL_TPS = 800.0
DEFAULT_ITL_MS = 15.0
DEFAULT_NETWORK_MBPS = 2500.0
DEFAULT_CACHE_LOOKUP_MS = 2.5
DEFAULT_CPU_SCHED_MS = 12.0
BLOCK_SIZE = 512

SUBSYSTEMS = [
    {"id": "network", "label": "Network", "color": "#6fa8e8", "order": 0},
    {"id": "storage", "label": "Storage / KV", "color": "#c9a227", "order": 1},
    {"id": "cpu", "label": "CPU / Scheduler", "color": "#9fb2c8", "order": 2},
    {"id": "gpu", "label": "GPU / Compute", "color": "#76b900", "order": 3},
]

HARDWARE_LAYERS = [
    {"id": "network", "label": "Network", "color": "#6fa8e8", "order": 0},
    {"id": "storage", "label": "Storage", "color": "#c9a227", "order": 1},
    {"id": "kv_cache", "label": "KV Cache", "color": "#e07a5f", "order": 2},
    {"id": "gpu", "label": "GPU", "color": "#76b900", "order": 3},
    {"id": "hbm", "label": "HBM", "color": "#b366ff", "order": 4},
]

HARDWARE_LINKS = [
    {"from": "network", "to": "storage"},
    {"from": "network", "to": "kv_cache"},
    {"from": "storage", "to": "kv_cache"},
    {"from": "kv_cache", "to": "gpu"},
    {"from": "gpu", "to": "hbm"},
    {"from": "storage", "to": "gpu"},
]

HARDWARE_LAYER_POSITIONS = {
    "network": [0.0, 2.5, -0.8],
    "storage": [-1.7, 1.2, 1.1],
    "kv_cache": [1.7, 1.2, 1.1],
    "gpu": [0.0, 0.0, 0.0],
    "hbm": [1.8, -0.35, -0.6],
}


RAG_HASH_KEYS = ("sys_prompt", "passages_ids", "history", "web_search", "user_input")


def _detect_json_trace_format(record: dict[str, Any]) -> str:
    if isinstance(record.get("hash_ids"), dict) or record.get("session_id"):
        return "ragpulse"
    return "mooncake"


def _synthetic_hash_ids(input_length: int, key: str) -> list[int]:
    blocks = max(1, min(24, (input_length + 511) // 512))
    seed = abs(hash(key)) % 900_000
    return [seed + i * 17 for i in range(blocks)]


def _csv_sample_stride(trace_path: Path, max_requests: int | None) -> int:
    if not max_requests:
        return 1
    approx_lines = max(trace_path.stat().st_size // 72, max_requests)
    return max(1, approx_lines // max_requests)


def _load_csv_trace(trace_path: Path, max_requests: int | None) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    session_index: dict[str, int] = {}
    next_session_lane = 0
    stride = _csv_sample_stride(trace_path, max_requests)
    name = trace_path.name.lower()

    with trace_path.open(newline="") as handle:
        reader = csv.DictReader(handle)
        fields = {f.strip(): f for f in (reader.fieldnames or [])}
        norm = {k.strip().lower(): v for k, v in fields.items()}

        if "timestamp" in norm and "contexttokens" in norm:
            trace_format = "azure"
            ts_key = norm["timestamp"]
            in_key = norm["contexttokens"]
            out_key = norm["generatedtokens"]
            line_idx = 0
            for record in reader:
                line_idx += 1
                if (line_idx - 1) % stride:
                    continue
                ts_raw = record[ts_key].strip()
                if ts_raw.endswith("+00:00"):
                    dt = datetime.fromisoformat(ts_raw)
                else:
                    dt = datetime.fromisoformat(ts_raw).replace(tzinfo=timezone.utc)
                timestamp_ms = dt.timestamp() * 1000.0
                input_length = int(float(record[in_key]))
                output_length = int(float(record[out_key]))
                session_id = f"ctx:{input_length // 256}"
                row: dict[str, Any] = {
                    "timestamp_ms": timestamp_ms,
                    "input_length": input_length,
                    "output_length": output_length,
                    "hash_ids": _synthetic_hash_ids(input_length, session_id),
                    "trace_format": trace_format,
                    "session_id": session_id,
                }
                if session_id not in session_index:
                    session_index[session_id] = next_session_lane
                    next_session_lane += 1
                row["session_lane"] = session_index[session_id]
                rows.append(row)
                if max_requests and len(rows) >= max_requests:
                    break

        elif "timestamp" in norm and "request tokens" in norm:
            trace_format = "burstgpt"
            ts_key = norm["timestamp"]
            in_key = norm["request tokens"]
            out_key = norm["response tokens"]
            model_key = norm.get("model")
            session_key = norm.get("session id")
            log_key = norm.get("log type")
            line_idx = 0
            for record in reader:
                line_idx += 1
                if (line_idx - 1) % stride:
                    continue
                ts_raw = float(record[ts_key])
                timestamp_ms = ts_raw * 1000.0
                input_length = int(float(record[in_key]))
                output_length = int(float(record[out_key]))
                model = record[model_key].strip() if model_key else "model"
                log_type = record[log_key].strip() if log_key else "log"
                if session_key and record.get(session_key):
                    session_id = str(record[session_key]).strip()
                else:
                    session_id = f"{model}:{log_type}:{int(ts_raw // 300)}"
                row = {
                    "timestamp_ms": timestamp_ms,
                    "input_length": input_length,
                    "output_length": output_length,
                    "hash_ids": _synthetic_hash_ids(input_length, session_id),
                    "trace_format": trace_format,
                    "session_id": session_id,
                }
                if session_id not in session_index:
                    session_index[session_id] = next_session_lane
                    next_session_lane += 1
                row["session_lane"] = session_index[session_id]
                rows.append(row)
                if max_requests and len(rows) >= max_requests:
                    break
        else:
            raise ValueError(f"Unsupported CSV schema in {trace_path}: {reader.fieldnames}")

    rows.sort(key=lambda r: (r["timestamp_ms"], r["input_length"]))
    return rows


def _parse_hash_ids(raw: Any) -> tuple[list[int], dict[str, list[int]]]:
    if isinstance(raw, dict):
        components: dict[str, list[int]] = {}
        flat: list[int] = []
        for key in RAG_HASH_KEYS:
            ids = raw.get(key) or []
            if key == "passages_ids" and not ids:
                ids = raw.get("passages") or []
            ids = [int(x) for x in ids]
            components[key] = ids
            flat.extend(ids)
        return flat, components
    return [int(x) for x in (raw or [])], {}


def _load_jsonl_trace(trace_path: Path, max_requests: int | None) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    session_index: dict[str, int] = {}
    next_session_lane = 0

    for line in trace_path.read_text().splitlines():
        line = line.strip()
        if not line:
            continue
        record = json.loads(line)
        trace_format = _detect_json_trace_format(record)
        ts_raw = float(record["timestamp"])
        timestamp_ms = ts_raw * 1000.0 if trace_format == "ragpulse" else ts_raw
        hash_ids, rag_components = _parse_hash_ids(record.get("hash_ids"))

        row: dict[str, Any] = {
            "timestamp_ms": timestamp_ms,
            "input_length": int(record["input_length"]),
            "output_length": int(record["output_length"]),
            "hash_ids": hash_ids,
            "trace_format": trace_format,
        }
        if rag_components:
            row["rag_components"] = rag_components

        session_id = record.get("session_id")
        if session_id:
            session_id = str(session_id)
            row["session_id"] = session_id
            if session_id not in session_index:
                session_index[session_id] = next_session_lane
                next_session_lane += 1
            row["session_lane"] = session_index[session_id]

        rows.append(row)
        if max_requests and len(rows) >= max_requests:
            break

    rows.sort(key=lambda r: (r["timestamp_ms"], r["input_length"]))
    return rows


def _load_trace(trace_path: Path, max_requests: int | None) -> list[dict[str, Any]]:
    suffix = trace_path.suffix.lower()
    if suffix == ".csv":
        return _load_csv_trace(trace_path, max_requests)
    return _load_jsonl_trace(trace_path, max_requests)


def _trace_title(trace_format: str, trace_path: Path) -> str:
    stem = trace_path.stem.lower()
    if trace_format == "ragpulse":
        return "RAGPulse"
    if trace_format == "azure":
        return "Azure LLM Conversation"
    if trace_format == "burstgpt":
        return "BurstGPT"
    if "toolagent" in stem or stem in {"mooncake_preview", "0_trace"}:
        return "Mooncake Tool & Agent"
    if "conversation" in stem or "conv" in stem:
        return "Mooncake Conversation"
    if "synthetic" in stem:
        return "Mooncake Synthetic"
    return trace_path.stem


def _trace_source_repo(trace_format: str) -> str | None:
    return {
        "ragpulse": "https://github.com/flashserve/RAGPulse",
        "azure": "https://github.com/Azure/AzurePublicDataset",
        "burstgpt": "https://github.com/HPMLL/BurstGPT",
    }.get(trace_format)


def _estimate_latency_ms(row: dict[str, Any], prefill_tps: float, itl_ms: float) -> float:
    prefill = (row["input_length"] / max(prefill_tps, 1.0)) * 1000.0
    decode = row["output_length"] * itl_ms
    return prefill + decode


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


def _enrich_request_metrics(row: dict[str, Any], *, prefill_tps: float, itl_ms: float) -> None:
    prefill_ms = (row["input_length"] / max(prefill_tps, 1.0)) * 1000.0
    decode_ms = row["output_length"] * itl_ms
    row["prefill_ms"] = prefill_ms
    row["decode_ms"] = decode_ms
    row["ttft_ms"] = prefill_ms
    row["itl_ms"] = itl_ms
    row["prefill_tput"] = prefill_tps
    row["decode_tput"] = (1000.0 / itl_ms) if row["output_length"] > 0 else 0.0
    row["metrics_source"] = row.get("metrics_source", "estimated")


def _percentile(values: list[float], p: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = (len(ordered) - 1) * p
    lo = int(math.floor(idx))
    hi = int(math.ceil(idx))
    if lo == hi:
        return ordered[lo]
    frac = idx - lo
    return ordered[lo] * (1.0 - frac) + ordered[hi] * frac


def _pipeline_weights(
    row: dict[str, Any],
    *,
    prefill_tps: float,
    itl_ms: float,
    network_mbps: float,
) -> dict[str, float]:
    """Split each request into Network / Storage / CPU / GPU pressure weights."""
    prefill_ms = (row["input_length"] / max(prefill_tps, 1.0)) * 1000.0
    decode_ms = row["output_length"] * itl_ms
    payload_mb = (row["input_length"] * 2.0) / (1024.0 * 1024.0)
    network_ms = (payload_mb / max(network_mbps, 1.0)) * 1000.0

    input_blocks = max(1, math.ceil(row["input_length"] / BLOCK_SIZE))
    prefix_blocks = max(1, len(row["hash_ids"]))
    cache_ratio = min(1.0, prefix_blocks / input_blocks)
    storage_ms = prefix_blocks * DEFAULT_CACHE_LOOKUP_MS + cache_ratio * prefill_ms * 0.22

    cpu_ms = DEFAULT_CPU_SCHED_MS + math.log10(max(row["input_length"], 1.0)) * 4.0
    gpu_ms = prefill_ms * (1.0 - cache_ratio * 0.35) + decode_ms

    weights = {
        "network": max(network_ms, 1.0),
        "storage": max(storage_ms, 1.0),
        "cpu": max(cpu_ms, 1.0),
        "gpu": max(gpu_ms, 1.0),
    }

    rag = row.get("rag_components")
    if rag:
        passage_chunks = len(rag.get("passages_ids") or [])
        web_chunks = len(rag.get("web_search") or [])
        history_chunks = len(rag.get("history") or [])
        weights["storage"] *= 1.0 + 0.1 * passage_chunks
        weights["network"] *= 1.0 + 0.18 * web_chunks + 0.04 * passage_chunks
        weights["cpu"] *= 1.0 + 0.06 * history_chunks
        weights["gpu"] *= 1.0 + 0.03 * len(rag.get("user_input") or [])

    total = sum(weights.values())
    return {k: v / total for k, v in weights.items()}


def _hardware_weights(
    row: dict[str, Any],
    *,
    prefill_tps: float,
    itl_ms: float,
    network_mbps: float,
) -> dict[str, float]:
    """Map each request into Network / Storage / KV cache / GPU / HBM pressure."""
    pipe = _pipeline_weights(
        row, prefill_tps=prefill_tps, itl_ms=itl_ms, network_mbps=network_mbps
    )
    input_blocks = max(1, math.ceil(row["input_length"] / BLOCK_SIZE))
    prefix_blocks = max(1, len(row["hash_ids"]))
    cache_ratio = min(1.0, prefix_blocks / input_blocks)

    storage_back = pipe["storage"] * (1.0 - cache_ratio * 0.65)
    kv_cache = pipe["storage"] * cache_ratio * 0.85 + pipe["cpu"] * 0.15
    gpu_core = pipe["gpu"] * 0.62
    hbm = pipe["gpu"] * 0.38 + min(row["input_length"] / 120_000.0, 0.2)

    weights = {
        "network": max(pipe["network"], 0.04),
        "storage": max(storage_back, 0.04),
        "kv_cache": max(kv_cache, 0.04),
        "gpu": max(gpu_core, 0.04),
        "hbm": max(hbm, 0.04),
    }
    total = sum(weights.values())
    return {k: v / total for k, v in weights.items()}


def _hardware_window(
    rows: list[dict[str, Any]],
    t_ms: float,
    baseline_latency_ms: float,
    breath: float,
    active: int,
) -> dict[str, Any]:
    layer_totals = {layer["id"]: 0.0 for layer in HARDWARE_LAYERS}
    active_rows = [r for r in rows if r["start_ms"] <= t_ms <= r["end_ms"]]
    for row in active_rows:
        ratio = max(1.0, row["latency_ms"] / baseline_latency_ms)
        stress = 1.0 + math.log10(ratio)
        for key in layer_totals:
            layer_totals[key] += row["hardware"][key] * stress

    if active_rows:
        layer_stress = [
            round(1.0 + 0.45 * (layer_totals[layer["id"]] / len(active_rows) - 1.0), 4)
            for layer in HARDWARE_LAYERS
        ]
    else:
        layer_stress = [1.0 for _ in HARDWARE_LAYERS]

    return {
        "t_ms": round(t_ms, 1),
        "breath": round(breath, 4),
        "active_requests": active,
        "layer_stress": layer_stress,
    }


STREET_COUNT = 5
STREET_POINTS = 36


def _warp_streets(x: float, y: float, z: float, breath: float) -> list[float]:
    """Warp schedule/lane/depth into a flowing 3D street manifold (not axis-aligned)."""
    theta = (x + 1.0) * math.pi
    R = 1.08 * breath
    r = 0.34 * (z + 1.0) * 0.5
    phi = y * math.pi * 0.9
    wx = (R + r * math.cos(phi)) * math.cos(theta) + 0.2 * y * math.sin(theta * 2.35)
    wy = (R + r * math.cos(phi)) * math.sin(theta) - 0.16 * z * math.cos(theta * 1.65)
    wz = r * math.sin(phi) + 0.34 * z * math.cos(y * math.pi * 0.55)
    return [wx, wy, wz]


def _subsystem_stress(
    rows: list[dict[str, Any]],
    t_ms: float,
    baseline_latency_ms: float,
) -> dict[str, float]:
    subsystem_totals = {s["id"]: 0.0 for s in SUBSYSTEMS}
    active_rows = [r for r in rows if r["start_ms"] <= t_ms <= r["end_ms"]]
    for row in active_rows:
        ratio = max(1.0, row["latency_ms"] / baseline_latency_ms)
        stress = 1.0 + math.log10(ratio)
        for key in subsystem_totals:
            subsystem_totals[key] += row["pipeline"][key] * stress
    if active_rows:
        return {
            k: 1.0 + 0.42 * (v / len(active_rows) - 1.0)
            for k, v in subsystem_totals.items()
        }
    return {k: 1.0 for k in subsystem_totals}


def _topology_hubs(breath: float, subsystem_stress: dict[str, float]) -> list[float]:
    hubs_flat: list[float] = []
    for si, sub in enumerate(SUBSYSTEMS):
        stress = subsystem_stress.get(sub["id"], 1.0)
        phase = 0.52 + 0.14 * (stress - 1.0)
        x = phase * 2.0 - 1.0
        y = (si / 3.0) * 2.0 - 1.0
        z = 0.42 * math.sin(phase * math.pi + si * 0.9)
        wx, wy, wz = _warp_streets(x, y, z, breath)
        hubs_flat.extend([wx, wy, wz])
    return hubs_flat


def _sample_topology_streets(
    duration_ms: float,
    breath: float,
    t_ms: float,
) -> list[float]:
    out: list[float] = []
    t_frac = t_ms / max(duration_ms, 1.0)
    for si in range(STREET_COUNT):
        for pi in range(STREET_POINTS):
            phase = pi / max(STREET_POINTS - 1, 1)
            x = phase * 2.0 - 1.0
            if si == STREET_COUNT - 1:
                y, z = 0.0, 0.0
            else:
                y = (si / 3.0) * 2.0 - 1.0
                z = 0.38 * math.sin(phase * math.pi * 2.0 + si * 1.15)
            ripple = 0.075 * breath * math.sin(phase * math.tau + t_frac * math.tau)
            x += ripple * 0.35
            y += ripple * 0.5
            z += ripple * 0.28
            wx, wy, wz = _warp_streets(x, y, z, breath)
            out.extend([wx, wy, wz])
    return out


def _topology_positions_for_window(
    rows: list[dict[str, Any]],
    base_positions: list[list[float]],
    t_ms: float,
    baseline_latency_ms: float,
) -> tuple[float, int, list[float]]:
    n = len(rows)
    if n == 0:
        return 1.0, 0, []

    raw: list[list[float]] = []
    active_stress: list[float] = []
    scales: list[float] = []

    for i, row in enumerate(rows):
        bx, by, bz = base_positions[i]
        start = row["start_ms"]
        end = row["end_ms"]
        in_flight = start <= t_ms <= end
        pending = t_ms < start

        ratio = max(1.0, row["latency_ms"] / baseline_latency_ms)
        stress = 1.0 + math.log10(ratio)
        if in_flight:
            active_stress.append(stress)

        elastic = 0.0
        if in_flight:
            elastic = 0.12 * (stress - 1.0)
        elif t_ms > end:
            elastic = 0.06 * (stress - 1.0)
        elif pending:
            elastic = -0.028

        lift = 0.0
        ripple = 0.0
        if in_flight:
            prog = (t_ms - start) / max(end - start, 1e-6)
            lift = 0.22 * math.sin(prog * math.pi)
            ripple = 0.09 * math.sin(prog * math.tau * 2.0)

        px = bx + elastic
        py = by + elastic * 0.4 * math.sin(bx * 2.65) + ripple * 0.55
        pz = bz + lift + elastic * 0.24 * math.cos(by * 2.15)
        raw.append([px, py, pz])

        if in_flight:
            scales.append(stress)
        elif pending:
            scales.append(0.78)
        else:
            scales.append(0.9 + 0.1 * min(stress - 1.0, 1.5))

    breath = 1.0
    if active_stress:
        breath = 1.0 + 0.36 * ((sum(active_stress) / len(active_stress)) - 1.0)

    active = sum(1 for row in rows if row["start_ms"] <= t_ms <= row["end_ms"])
    cx = sum(p[0] for p in raw) / n
    cy = sum(p[1] for p in raw) / n
    cz = sum(p[2] for p in raw) / n

    morphed_flat: list[float] = []
    for i, (px, py, pz) in enumerate(raw):
        s = scales[i] * breath
        mx = cx + (px - cx) * s
        my = cy + (py - cy) * s
        mz = cz + (pz - cz) * s
        wx, wy, wz = _warp_streets(mx, my, mz, breath)
        morphed_flat.extend([wx, wy, wz])

    return breath, active, morphed_flat


def _topology_window(
    rows: list[dict[str, Any]],
    base_positions: list[list[float]],
    t_ms: float,
    duration_ms: float,
    baseline_latency_ms: float,
) -> dict[str, Any]:
    breath, active, positions_flat = _topology_positions_for_window(
        rows, base_positions, t_ms, baseline_latency_ms
    )
    subsystem_stress = _subsystem_stress(rows, t_ms, baseline_latency_ms)
    hubs_flat = _topology_hubs(breath, subsystem_stress)
    street_flat = _sample_topology_streets(duration_ms, breath, t_ms)

    return {
        "t_ms": round(t_ms, 1),
        "breath": round(breath, 4),
        "active_requests": active,
        "positions_flat": [round(v, 5) for v in positions_flat],
        "street_flat": [round(v, 5) for v in street_flat],
        "hubs_flat": [round(v, 5) for v in hubs_flat],
        "hub_stress": [round(subsystem_stress[s["id"]], 4) for s in SUBSYSTEMS],
    }


def _apply_profile_metrics(rows: list[dict[str, Any]], profile_jsonl: Path) -> dict[str, int]:
    """Overlay measured UX metrics from profile_export.jsonl when counts align."""
    records: list[dict[str, Any]] = []
    for line in profile_jsonl.read_text().splitlines():
        if not line.strip():
            continue
        records.append(json.loads(line))

    applied = {
        "latency": 0,
        "ttft": 0,
        "itl": 0,
        "prefill_tput": 0,
        "decode_tput": 0,
    }
    for i, row in enumerate(rows):
        if i >= len(records):
            break
        metrics = records[i].get("metrics") or {}

        latency_ms = _metric_value(metrics.get("request_latency"))
        if latency_ms is not None:
            row["latency_ms"] = latency_ms
            row["latency_source"] = "measured"
            applied["latency"] += 1

        ttft_ms = _metric_value(metrics.get("time_to_first_token"))
        if ttft_ms is not None:
            row["ttft_ms"] = ttft_ms
            row["prefill_ms"] = ttft_ms
            applied["ttft"] += 1

        itl_ms = _metric_value(metrics.get("inter_token_latency"))
        if itl_ms is not None:
            row["itl_ms"] = itl_ms
            applied["itl"] += 1

        prefill_tput = _metric_value(metrics.get("prefill_throughput_per_user"))
        if prefill_tput is not None:
            row["prefill_tput"] = prefill_tput
            applied["prefill_tput"] += 1

        decode_tput = _metric_value(metrics.get("output_token_throughput_per_user"))
        if decode_tput is not None:
            row["decode_tput"] = decode_tput
            applied["decode_tput"] += 1

        if applied["latency"] or applied["ttft"] or applied["itl"]:
            row["metrics_source"] = "measured"
            if row.get("ttft_ms") is not None:
                row["decode_ms"] = max(row["latency_ms"] - row["ttft_ms"], 0.0)

    return applied


def _dashboard_window(
    rows: list[dict[str, Any]],
    t_ms: float,
    breath: float,
    baseline_latency_ms: float,
) -> dict[str, Any]:
    active_rows: list[dict[str, Any]] = []
    pending = 0
    completed = 0
    for row in rows:
        if row["start_ms"] <= t_ms <= row["end_ms"]:
            active_rows.append(row)
        elif t_ms < row["start_ms"]:
            pending += 1
        else:
            completed += 1

    in_prefill = 0
    in_decode = 0
    ttft_live: list[float] = []
    ttft_vals: list[float] = []
    itl_vals: list[float] = []
    latency_vals: list[float] = []
    prefill_tputs: list[float] = []
    decode_tputs: list[float] = []
    input_lens: list[float] = []
    output_lens: list[float] = []

    for row in active_rows:
        elapsed = t_ms - row["start_ms"]
        ttft_ms = float(row.get("ttft_ms") or row.get("prefill_ms") or 0.0)
        if elapsed < ttft_ms:
            in_prefill += 1
            ttft_live.append(elapsed)
        else:
            in_decode += 1
        ttft_vals.append(ttft_ms)
        itl_vals.append(float(row.get("itl_ms") or 0.0))
        latency_vals.append(float(row["latency_ms"]))
        prefill_tputs.append(float(row.get("prefill_tput") or 0.0))
        decode_tputs.append(float(row.get("decode_tput") or 0.0))
        input_lens.append(float(row["input_length"]))
        output_lens.append(float(row["output_length"]))

    stress_vals = [
        1.0 + math.log10(max(1.0, row["latency_ms"] / baseline_latency_ms))
        for row in active_rows
    ]
    stress_index = (sum(stress_vals) / len(stress_vals)) if stress_vals else 1.0

    return {
        "t_ms": round(t_ms, 1),
        "breath": round(breath, 4),
        "active": len(active_rows),
        "pending": pending,
        "completed": completed,
        "in_prefill": in_prefill,
        "in_decode": in_decode,
        "ttft_live_ms": round(sum(ttft_live) / len(ttft_live), 1) if ttft_live else 0.0,
        "ttft_p50_ms": round(_percentile(ttft_vals, 0.5), 1),
        "ttft_p90_ms": round(_percentile(ttft_vals, 0.9), 1),
        "itl_p50_ms": round(_percentile(itl_vals, 0.5), 2),
        "itl_p90_ms": round(_percentile(itl_vals, 0.9), 2),
        "latency_p50_ms": round(_percentile(latency_vals, 0.5), 1),
        "latency_p90_ms": round(_percentile(latency_vals, 0.9), 1),
        "latency_max_ms": round(max(latency_vals) if latency_vals else 0.0, 1),
        "prefill_tput": round(sum(prefill_tputs) / len(prefill_tputs), 1) if prefill_tputs else 0.0,
        "decode_tput": round(sum(decode_tputs) / len(decode_tputs), 1) if decode_tputs else 0.0,
        "input_tokens_avg": round(sum(input_lens) / len(input_lens), 0) if input_lens else 0.0,
        "output_tokens_avg": round(sum(output_lens) / len(output_lens), 0) if output_lens else 0.0,
        "stress_index": round(max(stress_index, breath), 3),
    }


def _lane_key(row: dict[str, Any]) -> int:
    if row.get("session_lane") is not None:
        return int(row["session_lane"])
    hash_ids = row.get("hash_ids") or []
    return hash_ids[0] if hash_ids else -1


def _base_positions(rows: list[dict[str, Any]], duration_ms: float) -> list[list[float]]:
    lanes = sorted({_lane_key(r) for r in rows})
    lane_index = {lane: i for i, lane in enumerate(lanes)}
    n_lanes = max(len(lanes), 1)

    max_isl = max((r["input_length"] for r in rows), default=1)
    max_log_isl = math.log10(max(max_isl, 1.0))

    # Golden-angle offsets within each timestamp burst so simultaneous requests don't stack.
    burst_slots: dict[float, int] = defaultdict(int)

    positions: list[list[float]] = []
    for row in rows:
        ts = row["timestamp_ms"]
        slot = burst_slots[ts]
        burst_slots[ts] += 1
        angle = slot * 2.399963229728653

        lane = lane_index[_lane_key(row)]
        lane_y = (lane / max(n_lanes - 1, 1)) * 2.0 - 1.0

        x = (ts / max(duration_ms, 1.0)) * 2.0 - 1.0
        z = math.log10(max(row["input_length"], 1.0)) / max(max_log_isl, 1e-6)
        z = z * 2.0 - 1.0

        # Small burst disk in Y-Z plane.
        radius = 0.04 + 0.012 * math.sqrt(slot)
        y = lane_y + radius * math.cos(angle)
        z += radius * math.sin(angle) * 0.35

        positions.append([x, y, z])
    return positions


def _build_edges(rows: list[dict[str, Any]]) -> list[dict[str, int | str]]:
    edges: list[dict[str, int | str]] = []
    seen: set[tuple[int, int]] = set()

    def add(u: int, v: int, edge_type: str) -> None:
        if u == v:
            return
        key = (min(u, v), max(u, v))
        if key in seen:
            return
        seen.add(key)
        edges.append({"u": u, "v": v, "type": edge_type})

    # Burst cohort chains (same timestamp).
    by_ts: dict[float, list[int]] = defaultdict(list)
    for idx, row in enumerate(rows):
        by_ts[row["timestamp_ms"]].append(idx)
    for indices in by_ts.values():
        indices.sort(key=lambda i: rows[i]["input_length"])
        for u, v in zip(indices, indices[1:]):
            add(u, v, "burst")

    # KV prefix family temporal chains (shared first hash block).
    by_prefix: dict[int, list[int]] = defaultdict(list)
    for idx, row in enumerate(rows):
        by_prefix[_lane_key(row)].append(idx)
    for indices in by_prefix.values():
        indices.sort(key=lambda i: rows[i]["timestamp_ms"])
        for u, v in zip(indices, indices[1:]):
            add(u, v, "cache")

    # Conversation session chains (RAGPulse multi-turn sessions).
    by_session: dict[str, list[int]] = defaultdict(list)
    for idx, row in enumerate(rows):
        session_id = row.get("session_id")
        if session_id:
            by_session[session_id].append(idx)
    for indices in by_session.values():
        indices.sort(key=lambda i: rows[i]["timestamp_ms"])
        for u, v in zip(indices, indices[1:]):
            add(u, v, "session")

    return edges


def _window_times(duration_ms: float, step_ms: float) -> list[float]:
    times: list[float] = []
    t = 0.0
    while t <= duration_ms + 1e-6:
        times.append(t)
        t += step_ms
    return times


def _scales_for_window(
    rows: list[dict[str, Any]],
    base_positions: list[list[float]],
    t_ms: float,
    baseline_latency_ms: float,
) -> tuple[float, int, list[float]]:
    active_stress: list[float] = []
    scales: list[float] = []

    for row in rows:
        start = row.get("start_ms", row["timestamp_ms"])
        end = row["end_ms"]
        in_flight = start <= t_ms <= end
        ratio = max(1.0, row["latency_ms"] / baseline_latency_ms)
        stress = 1.0 + math.log10(ratio)

        if in_flight:
            active_stress.append(stress)
            scale = stress
        elif t_ms < start:
            scale = 0.82
        else:
            scale = 0.92 + 0.08 * min(stress - 1.0, 1.5)

        scales.append(scale)

    breath = 1.0
    if active_stress:
        breath = 1.0 + 0.32 * ((sum(active_stress) / len(active_stress)) - 1.0)

    active = sum(1 for row in rows if row.get("start_ms", row["timestamp_ms"]) <= t_ms <= row["end_ms"])

    # Apply global breath around centroid.
    n = len(base_positions)
    if n == 0:
        return breath, active, scales

    cx = sum(p[0] for p in base_positions) / n
    cy = sum(p[1] for p in base_positions) / n
    cz = sum(p[2] for p in base_positions) / n

    morphed: list[float] = []
    for i, base in enumerate(base_positions):
        s = scales[i] * breath
        morphed.extend(
            [
                cx + (base[0] - cx) * s,
                cy + (base[1] - cy) * s,
                cz + (base[2] - cz) * s,
            ]
        )
    return breath, active, morphed


def export_layout(
    trace_path: Path,
    *,
    max_requests: int | None = None,
    window_step_ms: float = 30_000.0,
    prefill_tps: float = DEFAULT_PREFILL_TPS,
    itl_ms: float = DEFAULT_ITL_MS,
    profile_dir: Path | None = None,
) -> dict[str, Any]:
    rows = _load_trace(trace_path, max_requests)
    if not rows:
        raise ValueError(f"No records in {trace_path}")

    for row in rows:
        row["latency_ms"] = _estimate_latency_ms(row, prefill_tps, itl_ms)
        row["latency_source"] = "estimated"
        row["end_ms"] = row["timestamp_ms"] + row["latency_ms"]
        row["total_tokens"] = row["input_length"] + row["output_length"]
        row["prefix_blocks"] = len(row["hash_ids"])
        _enrich_request_metrics(row, prefill_tps=prefill_tps, itl_ms=itl_ms)
        row["pipeline"] = _pipeline_weights(
            row, prefill_tps=prefill_tps, itl_ms=itl_ms, network_mbps=DEFAULT_NETWORK_MBPS
        )
        row["hardware"] = _hardware_weights(
            row, prefill_tps=prefill_tps, itl_ms=itl_ms, network_mbps=DEFAULT_NETWORK_MBPS
        )

    measured: dict[str, int] = {}
    if profile_dir:
        profile_jsonl = profile_dir / "profile_export.jsonl"
        if profile_jsonl.exists():
            measured = _apply_profile_metrics(rows, profile_jsonl)
            for row in rows:
                if row.get("latency_source") == "measured":
                    row["end_ms"] = row["timestamp_ms"] + row["latency_ms"]

    t0 = min(r["timestamp_ms"] for r in rows)
    t1 = max(r["end_ms"] for r in rows)
    duration_ms = max(t1 - t0, 1.0)

    target_windows = 64
    if duration_ms / max(window_step_ms, 1.0) > target_windows:
        window_step_ms = duration_ms / target_windows

    for i, row in enumerate(rows):
        row["id"] = i
        row["start_ms"] = row["timestamp_ms"] - t0
        row["end_ms"] = row["end_ms"] - t0

    baseline_latency_ms = max(min(r["latency_ms"] for r in rows), 1.0)
    base_positions = _base_positions(rows, duration_ms)
    edges = _build_edges(rows)

    windows: list[dict[str, Any]] = []
    topology_windows: list[dict[str, Any]] = []
    hardware_windows: list[dict[str, Any]] = []
    dashboard_windows: list[dict[str, Any]] = []
    for t_ms in _window_times(duration_ms, window_step_ms):
        breath, active, positions_flat = _scales_for_window(
            rows, base_positions, t_ms, baseline_latency_ms
        )
        windows.append(
            {
                "t_ms": round(t_ms, 1),
                "breath": round(breath, 4),
                "active_requests": active,
                "positions_flat": [round(v, 5) for v in positions_flat],
            }
        )
        topology_windows.append(
            _topology_window(rows, base_positions, t_ms, duration_ms, baseline_latency_ms)
        )
        hardware_windows.append(
            _hardware_window(rows, t_ms, baseline_latency_ms, breath, active)
        )
        dashboard_windows.append(_dashboard_window(rows, t_ms, breath, baseline_latency_ms))

    max_tokens = max((r["total_tokens"] for r in rows), default=1)
    max_isl = max((r["input_length"] for r in rows), default=1)
    trace_format = rows[0].get("trace_format", "mooncake")
    n_prefix_lanes = len({_lane_key(r) for r in rows})

    ttft_vals = [float(r["ttft_ms"]) for r in rows if r.get("ttft_ms")]
    itl_vals = [float(r["itl_ms"]) for r in rows if r.get("itl_ms")]
    lat_vals = [float(r["latency_ms"]) for r in rows]
    decode_tputs = [float(r["decode_tput"]) for r in rows if r.get("decode_tput")]
    baseline_ttft_ms = max(min(ttft_vals) if ttft_vals else 1.0, 1.0)
    baseline_itl_ms = max(min(itl_vals) if itl_vals else itl_ms, 0.1)
    metric_availability = {
        "time_to_first_token": sum(1 for r in rows if r.get("metrics_source") == "measured" and r.get("ttft_ms")),
        "inter_token_latency": sum(1 for r in rows if r.get("metrics_source") == "measured" and r.get("itl_ms")),
        "request_latency": sum(1 for r in rows if r.get("latency_source") == "measured"),
    }
    if not metric_availability["time_to_first_token"]:
        metric_availability["time_to_first_token"] = len(ttft_vals)
    if not metric_availability["inter_token_latency"]:
        metric_availability["inter_token_latency"] = len(itl_vals)

    dashboard_scale = {
        "ttft_ms": round(_percentile(ttft_vals, 0.95) * 1.15 if ttft_vals else baseline_ttft_ms * 8, 1),
        "itl_ms": round(_percentile(itl_vals, 0.95) * 1.4 if itl_vals else baseline_itl_ms * 4, 2),
        "latency_ms": round(_percentile(lat_vals, 0.95) * 1.1 if lat_vals else baseline_latency_ms * 8, 1),
        "decode_tput": round(max(decode_tputs) * 1.1 if decode_tputs else prefill_tps, 1),
        "prefill_tput": round(prefill_tps * 1.2, 1),
        "stress_index": 2.2,
    }

    public_requests = []
    for r in rows:
        req: dict[str, Any] = {
            "id": r["id"],
            "start_ms": round(r["start_ms"], 1),
            "end_ms": round(r["end_ms"], 1),
            "input_length": r["input_length"],
            "output_length": r["output_length"],
            "total_tokens": r["total_tokens"],
            "prefix_blocks": r["prefix_blocks"],
            "prefix_lane": _lane_key(r),
            "latency_ms": round(r["latency_ms"], 2),
            "latency_source": r["latency_source"],
            "ttft_ms": round(float(r.get("ttft_ms") or 0.0), 2),
            "itl_ms": round(float(r.get("itl_ms") or 0.0), 3),
            "prefill_tput": round(float(r.get("prefill_tput") or 0.0), 2),
            "decode_tput": round(float(r.get("decode_tput") or 0.0), 2),
            "metrics_source": r.get("metrics_source", "estimated"),
            "size": round(math.sqrt(r["input_length"] / max(max_isl, 1)), 4),
            "pipeline": {k: round(v, 4) for k, v in r["pipeline"].items()},
            "hardware": {k: round(v, 4) for k, v in r["hardware"].items()},
        }
        if r.get("session_id"):
            req["session_id"] = r["session_id"]
        rag = r.get("rag_components")
        if rag:
            req["rag_components"] = {k: len(v) for k, v in rag.items()}
        public_requests.append(req)

    xs = [p[0] for p in base_positions]
    ys = [p[1] for p in base_positions]
    zs = [p[2] for p in base_positions]
    pad = 0.2
    extent = [min(xs) - pad, max(xs) + pad, min(ys) - pad, max(ys) + pad, min(zs) - pad, max(zs) + pad]

    title = _trace_title(trace_format, trace_path)
    axis_y = {
        "ragpulse": "conversation session + burst spread",
        "azure": "context cohort + burst spread",
        "burstgpt": "session / model lane + burst spread",
    }.get(trace_format, "KV prefix family + burst spread")
    mode = f"{trace_format}-trace-elastic-3d" if trace_format != "mooncake" else "mooncake-trace-elastic-3d"

    return {
        "meta": {
            "mode": mode,
            "trace_format": trace_format,
            "source": str(trace_path),
            "source_repo": _trace_source_repo(trace_format),
            "title": title,
            "duration_ms": round(duration_ms, 1),
            "duration_s": round(duration_ms / 1000.0, 1),
            "n_requests": len(rows),
            "n_edges": len(edges),
            "baseline_latency_ms": round(baseline_latency_ms, 2),
            "window_step_ms": window_step_ms,
            "prefill_tps": prefill_tps,
            "itl_ms": itl_ms,
            "measured_latencies": measured.get("latency", 0) if measured else 0,
            "measured_metrics": measured,
            "metric_availability": metric_availability,
            "baselines": {
                "latency_ms": round(baseline_latency_ms, 2),
                "ttft_ms": round(baseline_ttft_ms, 2),
                "itl_ms": round(baseline_itl_ms, 3),
                "prefill_tput": round(prefill_tps, 2),
                "decode_tput": round(max(decode_tputs) if decode_tputs else 1000.0 / max(itl_ms, 0.1), 2),
            },
            "dashboard_scale": dashboard_scale,
            "extent": extent,
            "max_tokens": max_tokens,
            "max_isl": max_isl,
            "n_prefix_lanes": n_prefix_lanes,
            "color_modes": ["latency", "input_length", "output_length", "prefix_blocks", "concurrency"],
            "axis_labels": {
                "x": "trace schedule time",
                "y": axis_y,
                "z": "input context depth",
            },
        },
        "base_positions": base_positions,
        "requests": public_requests,
        "edges": edges,
        "windows": windows,
        "topology": {
            "mode": "elastic-streets",
            "subsystems": SUBSYSTEMS,
            "pipeline_order": ["network", "storage", "cpu", "gpu"],
            "street_meta": {"streets": STREET_COUNT, "points_per_street": STREET_POINTS},
            "windows": topology_windows,
        },
        "hardware": {
            "mode": "stack-connectivity",
            "layers": HARDWARE_LAYERS,
            "links": HARDWARE_LINKS,
            "layer_order": [layer["id"] for layer in HARDWARE_LAYERS],
            "layer_positions": [
                [round(v, 4) for v in HARDWARE_LAYER_POSITIONS[layer["id"]]]
                for layer in HARDWARE_LAYERS
            ],
            "windows": hardware_windows,
        },
        "dashboard": {
            "mode": "ux-metrics",
            "windows": dashboard_windows,
        },
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "trace_path",
        type=Path,
        help="Mooncake/RAGPulse JSONL or Azure/BurstGPT CSV trace file",
    )
    parser.add_argument("-o", "--output", type=Path, default=None)
    parser.add_argument("--max-requests", type=int, default=None, help="Limit for quick previews")
    parser.add_argument("--window-step-ms", type=float, default=30_000.0)
    parser.add_argument("--prefill-tps", type=float, default=DEFAULT_PREFILL_TPS)
    parser.add_argument("--itl-ms", type=float, default=DEFAULT_ITL_MS)
    parser.add_argument(
        "--profile",
        type=Path,
        default=None,
        help="Optional AIPerf artifact dir to overlay measured latencies",
    )
    args = parser.parse_args()

    layout = export_layout(
        args.trace_path.resolve(),
        max_requests=args.max_requests,
        window_step_ms=args.window_step_ms,
        prefill_tps=args.prefill_tps,
        itl_ms=args.itl_ms,
        profile_dir=args.profile.resolve() if args.profile else None,
    )

    out = args.output or (args.trace_path.parent / f"{args.trace_path.stem}_elastic_3d.json")
    out.write_text(json.dumps(layout))
    print(f"Wrote {out}")
    print(
        f"  {layout['meta']['n_requests']} requests, "
        f"{layout['meta']['n_edges']} edges, "
        f"{len(layout['windows'])} windows, "
        f"{layout['meta']['duration_s']:.0f}s trace"
    )
    measured_metrics = layout["meta"].get("measured_metrics") or {}
    if measured_metrics:
        print(
            "  overlaid measured metrics: "
            f"latency={measured_metrics.get('latency', 0)}, "
            f"TTFT={measured_metrics.get('ttft', 0)}, "
            f"ITL={measured_metrics.get('itl', 0)}"
        )


if __name__ == "__main__":
    main()