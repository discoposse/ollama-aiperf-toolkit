#!/usr/bin/env bash
# Publish the trace explorer viewer to GitHub Pages (repo /docs/trace-explorer/).
#
# One-time setup (GitHub repo Settings → Pages):
#   Source: Deploy from branch "main", folder "/docs"
#
# Single trace:
#   ./publish-pages.sh /path/to/trace.jsonl [output.json]
#
# All Mooncake tracerator previews:
#   ./publish-mooncake-previews.sh
#
# Live URL (project site):
#   https://<org>.github.io/<repo>/trace-explorer/
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/trace-explorer"
TRACE_PATH="${1:-}"
OUT_NAME="${2:-}"
MAX_REQUESTS="${MAX_REQUESTS:-2000}"
WINDOW_STEP_MS="${WINDOW_STEP_MS:-30000}"

if [[ -z "$TRACE_PATH" ]]; then
  echo "Usage: $0 <trace.jsonl> [output.json]" >&2
  echo "  MAX_REQUESTS=2000 WINDOW_STEP_MS=30000 $0 trace.jsonl conversation_preview.json" >&2
  exit 1
fi
if [[ ! -f "$TRACE_PATH" ]]; then
  echo "error: trace file not found: $TRACE_PATH" >&2
  exit 1
fi

if [[ -z "$OUT_NAME" ]]; then
  stem="$(basename "$TRACE_PATH" | sed 's/\.[^.]*$//')"
  OUT_NAME="${stem%_trace}_preview.json"
  [[ "$OUT_NAME" == "_preview.json" ]] && OUT_NAME="${stem}_preview.json"
fi

mkdir -p "$OUT_DIR"

python3 "$SCRIPT_DIR/export_mooncake_trace_layout.py" "$TRACE_PATH" \
  -o "$OUT_DIR/$OUT_NAME" \
  --max-requests "$MAX_REQUESTS" \
  --window-step-ms "$WINDOW_STEP_MS"

if [[ "${WRITE_INDEX:-0}" == "1" ]]; then
  cp "$SCRIPT_DIR/viewer/mooncake3d.html" "$OUT_DIR/index.html"
fi

PREVIEW_MB="$(du -m "$OUT_DIR/$OUT_NAME" | awk '{print $1}')"
REMOTE="$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)"

echo ""
echo "Published to: $OUT_DIR"
echo "  mooncake3d.html"
echo "  $OUT_NAME (${PREVIEW_MB} MB, ${MAX_REQUESTS} requests)"
echo ""
if [[ "$REMOTE" =~ github.com[:/]([^/]+)/([^/.]+) ]]; then
  ORG="${BASH_REMATCH[1]}"
  REPO="${BASH_REMATCH[2]}"
  echo "Live URL after push:"
  echo "  https://${ORG}.github.io/${REPO}/trace-explorer/"
fi
echo ""
echo "Update aiperf-toolkit project site:"
echo "  git add docs/trace-explorer"
echo "  git commit -m \"Update trace explorer demo\""
echo "  git push"
echo ""
echo "Update standalone site (discoposse/trace-explorer):"
echo "  cp -r \"$OUT_DIR\"/* /path/to/trace-explorer/"
echo "  cd /path/to/trace-explorer && git add -A && git commit -m \"Update trace preview\" && git push"
echo ""
echo "First time only: GitHub → Settings → Pages → Branch main, folder /docs (or / for trace-explorer)"