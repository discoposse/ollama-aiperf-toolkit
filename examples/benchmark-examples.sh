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
echo "4. Using a different model (override variables)"
echo "------------------------------------------------"
cat <<EOF
MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./benchmark-examples.sh
EOF

echo ""
echo "Tip: Run with --help on the aiperf command for all available options."
