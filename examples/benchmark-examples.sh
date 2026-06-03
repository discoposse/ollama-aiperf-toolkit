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
