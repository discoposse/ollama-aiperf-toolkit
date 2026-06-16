#!/usr/bin/env bash
# Export an AIPerf artifact and launch the elastic trace replay viewer.
#
# Usage:
#   ./run.sh /path/to/artifact_dir
#   ./run.sh 'artifacts/qwen3.6:35b-openai-chat-concurrency1' --3d
#   ./run.sh /path/to/artifact_dir --port 8742 --window-step 2
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARTIFACT_DIR="${1:?Usage: $0 <artifact_dir> [--3d] [--port PORT] [--window-step SEC]}"
shift || true

PORT=8741
VIEWER="index.html"
DIM_FLAG=(--dimensions 2d)
WINDOW_STEP=3
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port) PORT="$2"; shift 2 ;;
    --3d) VIEWER="index3d.html"; DIM_FLAG=(--dimensions 3d); shift ;;
    --window-step) WINDOW_STEP="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

if [[ ! -f "$ARTIFACT_DIR/profile_export.jsonl" ]]; then
  echo "error: $ARTIFACT_DIR/profile_export.jsonl not found" >&2
  exit 1
fi

OUT_JSON="$ARTIFACT_DIR/trace_elastic_layout.json"
VIEWER_JSON="$SCRIPT_DIR/viewer/latest.json"
python3 "$SCRIPT_DIR/export_trace_layout.py" "$ARTIFACT_DIR" -o "$OUT_JSON" \
  "${DIM_FLAG[@]}" --window-step "$WINDOW_STEP"
cp "$OUT_JSON" "$VIEWER_JSON"

echo ""
echo "Exported: $OUT_JSON"
echo "Viewer:   http://127.0.0.1:${PORT}/viewer/${VIEWER}?data=latest.json"
echo "Press Ctrl+C to stop."
echo ""

cd "$SCRIPT_DIR"
python3 -m http.server "$PORT"