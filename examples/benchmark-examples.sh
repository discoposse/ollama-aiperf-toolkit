#!/bin/bash
#
# benchmark-examples.sh
#
# Ready-to-use AIPerf command examples against a local Ollama instance.
#
# Usage:
#   source ~/venv/bin/activate          # if you installed AIPerf in a venv
#   ./benchmark-examples.sh
#
# Make sure Ollama is running and your target model is pulled.
# For non-default models (e.g. Qwen), you must also provide a matching --tokenizer
# (Hugging Face repo ID). See section 4 below or the error message from AIPerf.

set -euo pipefail

MODEL="${MODEL:-granite4:350m}"
URL="${URL:-http://localhost:11434}"
TOKENIZER="${TOKENIZER:-ibm-granite/granite-4.0-micro}"

echo "=== AIPerf Benchmark Examples ==="
echo "Model    : $MODEL"
echo "Endpoint : $URL"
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
echo "Tip: Run with --help on the aiperf command for all available options."
echo "     See AIPerf docs for --use-server-token-count and tokenizer auto-detection."
