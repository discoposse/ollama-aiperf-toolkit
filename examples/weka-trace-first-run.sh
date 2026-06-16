#!/bin/bash
#
# weka-trace-first-run.sh
#
# Verified commands for replaying SemiAnalysis Weka agentic traces against a local
# vLLM server (Qwen/Qwen2.5-7B-Instruct). Retained from debugging session 2026-06-12.
#
# Prerequisites:
#   - SemiAnalysis aiperf fork installed in ~/venv (PyPI 0.9/0.10 lacks Weka loaders):
#       source ~/venv/bin/activate
#       pip install -e "git+https://github.com/SemiAnalysisAI/aiperf.git@cjq/agentx-v0.3#egg=aiperf"
#   - vLLM serving Qwen on port 8000; align max_model_len with --max-context-length below:
#       curl -s http://localhost:8000/v1/models | python3 -m json.tool
#
# Usage:
#   ./examples/weka-trace-first-run.sh          # full first test (10 requests)
#   ./examples/weka-trace-first-run.sh smoke    # quick smoke test (3 requests, ~4 min)
#   ./examples/weka-trace-first-run.sh full     # same as default
#
# Monitor (second terminal):
#   tail -f artifacts/Qwen_Qwen2.5-7B-Instruct-openai-chat-concurrency1/logs/aiperf.log
#
# Pitfalls this script avoids:
#   - Wrong dataset alias: use semianalysis_cc_traces_weka_with_subagents_060826_256k
#     (not semianalysis_cc_traces_weka_with_subagents_256k → older 052726 corpus)
#   - Configure timeout: full corpus needs AIPERF_*_TIMEOUT=1800 (default 300s)
#   - Context mismatch: --max-context-length must match vLLM max_model_len
#   - Worker race on mmap cache hit: delete cache so configure takes ~10s and worker
#     registers before PROFILING (fast cache hit → 0/10 hang with silent log)
#   - Inter-turn delays: cap with --inter-turn-delay-cap-seconds (raw traces have
#     multi-hour gaps)
#
# Healthy progress: log lines "done=1", "done=2", ... then "Exporting all records".
# First requests on large traces can take 1–3+ minutes each on Metal/vLLM.

set -euo pipefail

MODE="${1:-full}"

MODEL="${MODEL:-Qwen/Qwen2.5-7B-Instruct}"
URL="${URL:-http://localhost:8000/v1}"
DATASET="${DATASET:-semianalysis_cc_traces_weka_with_subagents_060826_256k}"
MAX_CONTEXT="${MAX_CONTEXT:-131072}"

# Bump configure timeouts before loading/reconstructing traces + mmap write
export AIPERF_DATASET_CONFIGURATION_TIMEOUT="${AIPERF_DATASET_CONFIGURATION_TIMEOUT:-1800}"
export AIPERF_SERVICE_PROFILE_CONFIGURE_TIMEOUT="${AIPERF_SERVICE_PROFILE_CONFIGURE_TIMEOUT:-1800}"

# Kill stale aiperf children from prior hung runs
pkill -9 -f 'aiperf ' 2>/dev/null || true

# Bust mmap cache to avoid worker-registration race (configure < 1s on cache hit)
CACHE_KEY_DIR="${HOME}/.cache/aiperf/dataset_mmap/9a436f01554619389d12fb578aab4c0e"
rm -rf "${CACHE_KEY_DIR}" 2>/dev/null || true

if [[ -f "${HOME}/venv/bin/activate" ]]; then
    # shellcheck source=/dev/null
    source "${HOME}/venv/bin/activate"
else
    echo "ERROR: ~/venv/bin/activate not found. Activate your aiperf venv first." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

echo "=== Weka trace first run ==="
echo "Mode           : ${MODE}"
echo "Model          : ${MODEL}"
echo "URL            : ${URL}"
echo "Dataset        : ${DATASET}"
echo "Max context    : ${MAX_CONTEXT}"
echo "Configure TO   : ${AIPERF_DATASET_CONFIGURATION_TIMEOUT}s"
echo ""

case "${MODE}" in
    smoke)
        echo "Running smoke test (3 requests, ~4 minutes)..."
        aiperf profile \
            --model "${MODEL}" \
            --url "${URL}" \
            --public-dataset "${DATASET}" \
            --num-dataset-entries 10 \
            --max-context-length "${MAX_CONTEXT}" \
            --request-count 3 \
            --concurrency 1 \
            --inter-turn-delay-cap-seconds 5 \
            --ui none
        ;;
    full)
        echo "Running first test (10 requests, expect ~15–25 minutes)..."
        aiperf profile \
            --model "${MODEL}" \
            --url "${URL}" \
            --public-dataset "${DATASET}" \
            --num-dataset-entries 100 \
            --max-context-length "${MAX_CONTEXT}" \
            --request-count 10 \
            --concurrency 1 \
            --inter-turn-delay-cap-seconds 60 \
            --ui simple
        ;;
    *)
        echo "Unknown mode: ${MODE}" >&2
        echo "Usage: $0 [smoke|full]" >&2
        exit 1
        ;;
esac