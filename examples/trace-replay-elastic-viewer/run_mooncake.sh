#!/usr/bin/env bash
# Export a Mooncake trace JSONL and launch the elastic 3D viewer.
#
# Usage:
#   ./run_mooncake.sh /path/to/toolagent_trace.jsonl
#   ./run_mooncake.sh trace.jsonl --max-requests 2000   # quick preview
#   ./run_mooncake.sh trace.jsonl --profile artifacts/my-replay/
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TRACE_PATH="${1:?Usage: $0 <trace.jsonl> [--max-requests N] [--window-step-ms MS] [--profile DIR] [--port PORT]}"
shift || true

PORT=8741
MAX_REQUESTS=""
WINDOW_STEP_MS=30000
PROFILE_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port) PORT="$2"; shift 2 ;;
    --max-requests) MAX_REQUESTS="$2"; shift 2 ;;
    --window-step-ms) WINDOW_STEP_MS="$2"; shift 2 ;;
    --profile) PROFILE_DIR="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

if [[ ! -f "$TRACE_PATH" ]]; then
  echo "error: trace file not found: $TRACE_PATH" >&2
  exit 1
fi

OUT_JSON="$SCRIPT_DIR/viewer/mooncake_latest.json"
CMD=(python3 "$SCRIPT_DIR/export_mooncake_trace_layout.py" "$TRACE_PATH" -o "$OUT_JSON" --window-step-ms "$WINDOW_STEP_MS")
[[ -n "$MAX_REQUESTS" ]] && CMD+=(--max-requests "$MAX_REQUESTS")
[[ -n "$PROFILE_DIR" ]] && CMD+=(--profile "$PROFILE_DIR")

"${CMD[@]}"

echo ""
echo "Exported: $OUT_JSON"
echo "Viewer:   http://127.0.0.1:${PORT}/viewer/mooncake3d.html?data=mooncake_latest.json"
echo "          Fabric (default) · ?view=topology (streets) · ?view=stack (hardware)"
echo "Press Ctrl+C to stop."
echo ""

cd "$SCRIPT_DIR"
python3 -m http.server "$PORT"