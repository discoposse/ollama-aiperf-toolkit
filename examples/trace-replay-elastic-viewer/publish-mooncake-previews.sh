#!/usr/bin/env bash
# Export all trace previews for GitHub Pages (viewer is published as index.html).
#
# Usage:
#   ./publish-mooncake-previews.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/trace-explorer"
TRACES_ROOT="${TRACES_ROOT:-/Users/ewright/Documents/tracerator/Mooncake/traces}"
RAGPULSE_ROOT="${RAGPULSE_ROOT:-/Users/ewright/Documents/RAGPulse}"
RAGPULSE_TRACE="${RAGPULSE_TRACE:-$RAGPULSE_ROOT/data/0_trace.jsonl}"
if [[ ! -f "$RAGPULSE_TRACE" && -f "$RAGPULSE_ROOT/0_trace.jsonl" ]]; then
  RAGPULSE_TRACE="$RAGPULSE_ROOT/0_trace.jsonl"
fi
TRACE_CACHE="$SCRIPT_DIR/traces"
AZURE_CSV="${AZURE_CSV:-$TRACE_CACHE/AzureLLMInferenceTrace_conv_1week.csv}"
BURSTGPT_CSV="${BURSTGPT_CSV:-$TRACE_CACHE/BurstGPT_without_fails_1.csv}"

mkdir -p "$TRACE_CACHE"

if [[ ! -f "$AZURE_CSV" ]]; then
  echo "Downloading Azure LLM conversation trace..."
  curl -fsSL -o "$AZURE_CSV" \
    "https://github.com/Azure/AzurePublicDataset/releases/download/dataset-llm-2024/AzureLLMInferenceTrace_conv_1week.csv"
fi

if [[ ! -f "$BURSTGPT_CSV" ]]; then
  echo "Downloading BurstGPT trace..."
  curl -fsSL -o "$BURSTGPT_CSV" \
    "https://github.com/HPMLL/BurstGPT/releases/download/v2.0/BurstGPT_without_fails_1.csv"
fi

publish_one() {
  local trace_path="$1"
  local out_name="$2"
  if [[ ! -f "$trace_path" ]]; then
    echo "skip (not found): $trace_path" >&2
    return 0
  fi
  echo "==> $trace_path -> $out_name"
  WRITE_INDEX=0 "$SCRIPT_DIR/publish-pages.sh" "$trace_path" "$out_name"
}

publish_one "$TRACES_ROOT/toolagent_trace.jsonl" "mooncake_preview.json"
publish_one "$TRACES_ROOT/conversation_trace.jsonl" "conversation_preview.json"
publish_one "$TRACES_ROOT/synthetic_trace.jsonl" "synthetic_preview.json"
publish_one "$RAGPULSE_TRACE" "ragpulse_preview.json"
publish_one "$AZURE_CSV" "azure_conversation_preview.json"
publish_one "$BURSTGPT_CSV" "burstgpt_preview.json"

cp "$SCRIPT_DIR/viewer/mooncake3d.html" "$OUT_DIR/index.html"
cat > "$OUT_DIR/mooncake3d.html" <<'EOF'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>Trace Explorer</title>
  <script>location.replace('./' + location.search + location.hash);</script>
</head>
<body></body>
</html>
EOF

echo ""
echo "Published viewer root: $OUT_DIR/index.html"
ls -lh "$OUT_DIR"/*.json 2>/dev/null || true
echo ""
echo "Push standalone site:"
echo "  cp -r \"$OUT_DIR\"/* /path/to/trace-explorer/ && cd /path/to/trace-explorer && git add -A && git commit -m \"Update trace previews\" && git push"