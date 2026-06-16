#!/bin/bash
#
# benchmark-examples.sh
#
# Ready-to-use AIPerf command examples against a local Ollama or vLLM instance.
#
# Usage:
#   source ~/venv/bin/activate          # if you installed AIPerf in a venv
#   ./benchmark-examples.sh
#   ENGINE=vllm ./benchmark-examples.sh   # for vLLM (url auto-adjusts to :8000/v1)
#
# Make sure your inference server (Ollama or 'vllm serve ...') is running and model is available.
# For non-default models (e.g. Qwen), you must also provide a matching --tokenizer
# (Hugging Face repo ID). See section 4 below or the error message from AIPerf.
#
# vLLM (especially vllm-metal on macOS) exposes more tuning options (quant, scheduling, etc.)
# than Ollama when targeted by aiperf.

set -euo pipefail

MODEL="${MODEL:-granite4:350m}"
URL="${URL:-http://localhost:11434}"
TOKENIZER="${TOKENIZER:-ibm-granite/granite-4.0-micro}"
ENGINE="${ENGINE:-ollama}"  # ollama | vllm  (affects default URL if not overridden)

if [[ -z "${URL:-}" || "$URL" == "http://localhost:11434" ]]; then
    if [[ "$ENGINE" == "vllm" ]]; then
        URL="http://localhost:8000/v1"
    fi
fi

echo "=== AIPerf Benchmark Examples ==="
echo "Model    : $MODEL"
echo "Endpoint : $URL"
echo "Engine   : $ENGINE (affects default URL)"
echo ""

echo "1. Basic quick test (10 requests)"
echo "-----------------------------------"
cat <<EOF
aiperf profile \\
  --model "$MODEL" \\
  --streaming \\
  --endpoint-type chat \\
  --tokenizer "$TOKENIZER" \\
  --url "$URL" \\
  --request-count 10
EOF

echo ""
echo "2. Moderate load test (50 requests, 4 concurrent)"
echo "-------------------------------------------------"
cat <<EOF
aiperf profile \\
  --model "$MODEL" \\
  --streaming \\
  --endpoint-type chat \\
  --tokenizer "$TOKENIZER" \\
  --url "$URL" \\
  --concurrency 4 \\
  --request-count 50
EOF

echo ""
echo "3. Higher concurrency stress test"
echo "----------------------------------"
cat <<EOF
aiperf profile \\
  --model "$MODEL" \\
  --streaming \\
  --endpoint-type chat \\
  --tokenizer "$TOKENIZER" \\
  --url "$URL" \\
  --concurrency 8 \\
  --request-count 100
EOF

echo ""
echo "4. Using a Qwen model (common for larger context / newer models)"
echo "----------------------------------------------------------------"
cat <<EOF
# Note: Use the *Hugging Face* tokenizer repo ID, NOT the Ollama model tag.
# Common Qwen tokenizers:
#   Qwen/Qwen2.5-7B-Instruct
#   Qwen/Qwen2.5-32B-Instruct
#   Qwen/Qwen3-8B
#   Qwen/Qwen3.6-35B-A3B  (for qwen3.6:35b / Qwen3.6-35B-A3B variants)
#
# If the tokenizer still fails to load (network, cache, or unsupported variant):
#   add --use-server-token-count to the aiperf command.
#   (This skips client-side tokenization; required for some non-HF or custom tokenizers.)
MODEL="qwen3.6:35b" TOKENIZER="Qwen/Qwen3.6-35B-A3B" ./benchmark-examples.sh
EOF

echo ""
echo "5. vLLM example (more tuning than Ollama; macOS uses vllm-metal)"
echo "----------------------------------------------------------------"
cat <<EOF
# On macOS (after ./...setup... --with-vllm ):
#   source ~/.venv-vllm-metal/bin/activate
#   vllm serve Qwen/Qwen2.5-7B-Instruct --port 8000
#
# Then (in aiperf venv):
MODEL="Qwen/Qwen2.5-7B-Instruct" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" \\
  URL="http://localhost:8000/v1" ENGINE=vllm ./benchmark-examples.sh

# Or directly:
aiperf profile \\
  --model "Qwen/Qwen2.5-7B-Instruct" \\
  --streaming \\
  --endpoint-type chat \\
  --tokenizer "Qwen/Qwen2.5-7B-Instruct" \\
  --url "http://localhost:8000/v1" \\
  --request-count 10
EOF

echo ""
echo "Tip: Run with --help on the aiperf command for all available options."
echo "     See AIPerf docs for --use-server-token-count and tokenizer auto-detection."
echo "     vLLM supports many extra server flags (see vllm serve --help) for tuning throughput/latency."

echo ""
echo "6. Mooncake / Tracerator trace replay (real production-derived bursts + KV prefix sharing)"
echo "-----------------------------------------------------------------------------------------"
cat <<'EOF'
# Tracerator (https://github.com/ewright/tracerator or local ../tracerator)
# produces authentic Mooncake-format traces (timestamp + input_length + output_length + hash_ids).
# AIPerf has native support via --custom-dataset-type mooncake_trace.
#
# The hash_ids enable realistic KV-cache hit simulation (prefix reuse) instead of random data.
# --fixed-schedule makes AIPerf send requests at the *exact* millisecond timestamps (preserves bursts).

# Prerequisites (in your aiperf venv):
#   pip install aiperf

# Example using the small demo trace from a sibling tracerator checkout
# (adjust path; the demo is only ~600 lines so it's great for quick local validation)
TRACE="../../tracerator/Mooncake/trace_gen/examples/demo_conversation_1.5x.jsonl"

# Static analysis first (no server needed) — distributions + estimated cache behavior from hash_ids
aiperf analyze-trace "$TRACE" --output-file /tmp/tracerator-analysis.json --block-size 512

# Full replay with exact timing (recommended to validate "play out the traces properly")
aiperf profile \
  --model "Qwen/Qwen3-0.6B" \
  --endpoint-type chat \
  --streaming \
  --url "http://localhost:8000/v1" \
  --input-file "$TRACE" \
  --custom-dataset-type mooncake_trace \
  --fixed-schedule \
  --tokenizer "Qwen/Qwen3-0.6B"

# Or: same workload shape but drive the server at max speed (ignore captured timestamps)
aiperf profile \
  --model "Qwen/Qwen3-0.6B" \
  --endpoint-type chat \
  --streaming \
  --url "http://localhost:8000/v1" \
  --input-file "$TRACE" \
  --custom-dataset-type mooncake_trace \
  --no-fixed-schedule \
  --concurrency 4 \
  --tokenizer "Qwen/Qwen3-0.6B"

# For the full original Mooncake arXiv trace (23k lines, very long contexts) always subset first:
#   head -n 30 mooncake_trace.jsonl > tiny.jsonl
# Then use --input-file tiny.jsonl ...
#
# Convenient wrapper lives in the tracerator repo:
#   cd ../tracerator
#   ./scripts/validate-with-aiperf.sh --with-replay --subset 30
#   TRACE_FILE=... ./scripts/validate-with-aiperf.sh --with-replay
#
# Full local stack (Ollama/vLLM + aiperf + LMCache etc.) setup: see the toolkit README and
# the platform validate scripts (they understand ENGINE=vllm etc.).
EOF

echo ""
echo "7. SemiAnalysis Weka agentic trace replay (Claude Code production traces)"
echo "-------------------------------------------------------------------------"
cat <<'EOF'
# HuggingFace corpus (public, no auth):
#   https://huggingface.co/datasets/semianalysisai/cc-traces-weka-with-subagents-060826-256k
#
# Real multi-turn agentic-coding sessions with sub-agent fan-out, hash_ids for KV-cache
# replay, and per-request timing. Designed for benchmarking inference servers on long,
# bursty, cache-heavy workloads — not synthetic 1-turn prompts.
#
# IMPORTANT — PyPI aiperf does NOT include this loader yet.
# If you run:
#   aiperf profile --public-dataset semianalysis_cc_traces_weka_with_subagents_256k ...
# against pip-installed aiperf (0.9.0 / 0.10.0), you get a validation error listing only
# sharegpt, aimo, speed_bench_*, etc. The Weka public-dataset loaders live in SemiAnalysis's
# aiperf fork until they land upstream.
#
# Install the fork (editable; replaces PyPI aiperf in your venv):
#   source ~/venv/bin/activate
#   pip install -e "git+https://github.com/SemiAnalysisAI/aiperf.git@cjq/agentx-v0.3#egg=aiperf"
#
# Verify the loader is registered:
#   aiperf plugins public_dataset_loader | grep semianalysis
#
# IMPORTANT — dataset name must match the HuggingFace repo you want.
# The HF card for 060826-256k suggests:
#   --public-dataset semianalysis_cc_traces_weka_with_subagents_256k
# but that alias points at the *older* 052726-256k corpus (470 traces), not 060826-256k.
# For the June 2026 256k-capped corpus (391 traces), use:
#   --public-dataset semianalysis_cc_traces_weka_with_subagents_060826_256k
#
# List all pinned aliases after installing the fork:
#   aiperf plugins public_dataset_loader | grep semianalysis
#
# Prerequisites:
#   - vLLM (or other OpenAI-compatible server) running, e.g.:
#       vllm serve Qwen/Qwen2.5-7B-Instruct --port 8000
#   - First run downloads ~642 MB from HuggingFace (cached locally afterward).
#   - Dataset load/configure can take several minutes on this corpus (391 traces
#     → ~75s reconstruct + several more minutes to mmap 1300+ conversations).
#     PyPI/fork default timeout is only 300s — bump both before a full run:
export AIPERF_DATASET_CONFIGURATION_TIMEOUT=1800
export AIPERF_SERVICE_PROFILE_CONFIGURE_TIMEOUT=1800
#
# vLLM /v1/metrics 404s in the server log are normal (aiperf probing Prometheus).
# If vLLM shows one POST then goes quiet during configure, profiling has not
# started yet — tail artifacts/*/logs/aiperf.log for progress lines like
# "reconstructed N/391" and "Memory-mapped backing store initialized".
#
# Quick smoke test (1 request, no dashboard):
aiperf profile \
  --model "Qwen/Qwen2.5-7B-Instruct" \
  --url "http://localhost:8000/v1" \
  --endpoint-type chat \
  --streaming \
  --tokenizer "Qwen/Qwen2.5-7B-Instruct" \
  --public-dataset semianalysis_cc_traces_weka_with_subagents_060826_256k \
  --request-count 1 \
  --ui none
#
# IMPORTANT — match --max-context-length to your server's actual max_model_len.
# Check with: curl -s http://localhost:8000/v1/models | python3 -m json.tool
# Default vLLM for Qwen2.5-7B is 32768. Setting 256000 lets 200k-token trace
# requests through and vLLM rejects them (VLLMValidationError: prompt + output
# exceeds max context). Either raise the server limit OR lower aiperf's filter:
#
#   # Option A: longer server context (if GPU/RAM allows)
#   # vLLM 0.22+ (incl. vllm-metal): --rope-scaling is gone; use --hf-overrides
#   vllm serve Qwen/Qwen2.5-7B-Instruct --port 8000 \
#     --hf-overrides '{"rope_parameters":{"rope_type":"yarn","factor":4.0,"original_max_position_embeddings":32768,"rope_theta":1000000}}' \
#     --max-model-len 131072
#   # then use --max-context-length 131072 in aiperf
#   # Safer on Mac: factor 2.0 → 65536 context:
#   #   --hf-overrides '{"rope_parameters":{"rope_type":"yarn","factor":2.0,"original_max_position_embeddings":32768,"rope_theta":1000000}}' \
#   #   --max-model-len 65536
#
#   # Option B: keep default 32k vLLM — filter traces to fit (many dropped)
#   # use --max-context-length 32768 (or 30000 for safety margin)
#
# Full replay on a 32k vLLM server (loads traces that fit; most of the 256k
# corpus will be dropped at load time):
aiperf profile \
  --model "Qwen/Qwen2.5-7B-Instruct" \
  --url "http://localhost:8000/v1" \
  --endpoint-type chat \
  --streaming \
  --tokenizer "Qwen/Qwen2.5-7B-Instruct" \
  --public-dataset semianalysis_cc_traces_weka_with_subagents_060826_256k \
  --num-dataset-entries 391 \
  --use-server-token-count \
  --max-context-length 32768 \
  --concurrency 4 \
  --benchmark-duration 900
#
# Full replay on a ~256k-context server (restart vLLM with --max-model-len first):
# aiperf profile ... --max-context-length 256000 ...
#
# Canonical AgentX-MVP rules (locks warmup, idle-gap cap, etc.; requires >= 900s duration):
aiperf profile \
  --scenario inferencex-agentx-mvp \
  --model "Qwen/Qwen2.5-7B-Instruct" \
  --url "http://localhost:8000/v1" \
  --endpoint-type chat \
  --streaming \
  --tokenizer "Qwen/Qwen2.5-7B-Instruct" \
  --public-dataset semianalysis_cc_traces_weka_with_subagents_060826_256k \
  --num-dataset-entries 391 \
  --use-server-token-count \
  --max-context-length 256000 \
  --concurrency 32 \
  --benchmark-duration 900
#
# See SemiAnalysis aiperf docs/tutorials/agentx-mvp.md and weka-trace.md in the fork
# for loader behavior, model remapping, and submission_valid output fields.
EOF
