#!/bin/bash
#
# validate-ollama-aiperf.sh 
#
# Post-Installation Validation / Smoke Test Script
#
# Purpose:
#   Run after `setup-ollama-aiperf.sh` (or any manual deployment) to verify
#   that the full stack is healthy and ready for AIPerf benchmarking.
#
#   This script performs:
#     - Environment and group checks
#     - Docker functionality test
#     - Ollama service + API health
#     - Model presence verification
#     - Optional light end-to-end AIPerf benchmark
#     - Generates a clear validation report
#
# Usage:
#   ./validate-ollama-aiperf.sh
#   ./validate-ollama-aiperf.sh --with-benchmark
#   ./validate-ollama-aiperf.sh --quick
#   TARGET_MODEL="llama3.2:3b" ./validate-ollama-aiperf.sh --with-benchmark
#
# Exit codes:
#   0 = All critical checks passed
#   1 = One or more critical failures
#   2 = Warnings only (non-critical issues)
#

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================
TARGET_MODEL="${TARGET_MODEL:-granite4:350m}"
TOKENIZER="${TOKENIZER:-ibm-granite/granite-4.0-micro}"
# For Qwen models override with e.g. "Qwen/Qwen2.5-7B-Instruct" or "Qwen/Qwen3.6-35B-A3B"
# (must be a valid Hugging Face tokenizer repo. Use --use-server-token-count if it fails)
VENV_DIR="${VENV_DIR:-$HOME/venv}"
ENGINE="${ENGINE:-ollama}"

RUN_BENCHMARK=false
QUICK_MODE=false
VERBOSE=false

# =============================================================================
# STATE
# =============================================================================
SCRIPT_NAME=$(basename "$0")
START_TIME=$(date +%s)

PASSED=0
WARNED=0
FAILED=0
declare -a RESULTS=()

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# =============================================================================
# HELPERS
# =============================================================================

log()   { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
ok()    { echo -e "${GREEN}✓ PASS${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠ WARN${NC} $*"; }
fail()  { echo -e "${RED}✗ FAIL${NC} $*"; }
info()  { echo -e "${CYAN}→${NC} $*"; }

record() {
    local status="$1"; shift
    local msg="$*"

    case "$status" in
        PASS) PASSED=$((PASSED+1)); color=$GREEN; symbol="✓" ;;
        WARN) WARNED=$((WARNED+1)); color=$YELLOW; symbol="⚠" ;;
        FAIL) FAILED=$((FAILED+1)); color=$RED; symbol="✗" ;;
    esac

    RESULTS+=("${status}|${msg}")
    printf "  [${color}%-4s${NC}] %s\n" "$symbol" "$msg"
}

command_exists() { command -v "$1" >/dev/null 2>&1; }

print_header() {
    echo ""
    echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}$*${NC}"
    echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════${NC}"
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --with-benchmark|--run-benchmark|-b)
            RUN_BENCHMARK=true
            shift
            ;;
        --quick|-q)
            QUICK_MODE=true
            shift
            ;;
        --verbose|-v)
            VERBOSE=true
            shift
            ;;
        --engine)
            ENGINE="$2"; shift 2
            ;;
        -h|--help)
            cat <<EOF
Usage: $SCRIPT_NAME [options]

Options:
  --with-benchmark, -b    Run a small end-to-end AIPerf benchmark (3 requests)
  --quick, -q             Skip the benchmark even if --with-benchmark is set
  --verbose, -v           Show more detailed output
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Model to validate (default: granite4:350m)
  VENV_DIR=...            Path to AIPerf venv (default: ~/venv)

Examples:
  ./validate-ollama-aiperf.sh
  ./validate-ollama-aiperf.sh --with-benchmark
  TARGET_MODEL="qwen2.5:3b" ./validate-ollama-aiperf.sh -b
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

# =============================================================================
# TEST FUNCTIONS
# =============================================================================

test_environment() {
    print_header "1. ENVIRONMENT & USER GROUPS"

    record "PASS" "Hostname: $(hostname)"
    record "PASS" "User: $USER"

    # Groups
    if groups "$USER" | grep -qw docker; then
        record "PASS" "User is in 'docker' group"
    else
        record "FAIL" "User is NOT in 'docker' group (docker commands may need sudo)"
    fi

    if groups "$USER" | grep -qw ollama; then
        record "PASS" "User is in 'ollama' group"
    else
        record "WARN" "User is NOT in 'ollama' group (ollama may need sudo)"
    fi
}

test_docker() {
    print_header "2. DOCKER HEALTH"

    if ! command_exists docker; then
        record "FAIL" "Docker binary not found"
        return
    fi

    local docker_ver
    docker_ver=$(docker --version 2>/dev/null || echo "unknown")
    record "PASS" "Docker present: $docker_ver"

    if docker info >/dev/null 2>&1; then
        record "PASS" "Docker daemon is responsive (docker info works)"
    else
        record "FAIL" "Docker daemon is not responding (try 'sudo systemctl status docker')"
    fi

    # Lightweight smoke test
    if docker run --rm hello-world >/dev/null 2>&1; then
        record "PASS" "Docker can run containers (hello-world)"
    else
        record "FAIL" "Docker failed to run hello-world container"
    fi
}

test_ollama_service() {
    print_header "3. OLLAMA SERVICE & API"

    if ! command_exists ollama; then
        record "FAIL" "Ollama binary not found in PATH"
        return
    fi

    local ollama_ver
    ollama_ver=$(ollama --version 2>/dev/null || echo "unknown")
    record "PASS" "Ollama binary: $ollama_ver"

    # Service status
    if systemctl is-active --quiet ollama 2>/dev/null; then
        record "PASS" "ollama systemd service is active"
    else
        record "FAIL" "ollama systemd service is not active"
    fi

    # API version
    local api_version
    api_version=$(curl -s --max-time 5 http://localhost:11434/api/version 2>/dev/null || echo "FAILED")
    if [[ "$api_version" == *"version"* ]]; then
        record "PASS" "Ollama API responding on localhost:11434"
        if $VERBOSE; then
            echo "    Response: $api_version"
        fi
    else
        record "FAIL" "Ollama API not responding on localhost:11434"
    fi
}

test_model() {
    print_header "4. MODEL AVAILABILITY"

    local models
    models=$(ollama list 2>/dev/null || echo "")

    if [[ -z "$models" ]]; then
        record "FAIL" "Could not list models (ollama list failed)"
        return
    fi

    if echo "$models" | grep -q "$TARGET_MODEL"; then
        record "PASS" "Target model '$TARGET_MODEL' is present"
    else
        record "FAIL" "Target model '$TARGET_MODEL' is NOT installed"
        echo ""
        echo "    Currently installed models:"
        echo "$models" | sed 's/^/    /'
        echo ""
        echo "    Fix: ollama pull $TARGET_MODEL"
    fi

    # Quick tags API check
    local tags
    tags=$(curl -s --max-time 5 http://localhost:11434/api/tags 2>/dev/null || echo "")
    if echo "$tags" | grep -q "$TARGET_MODEL"; then
        record "PASS" "Model visible via API /api/tags"
    else
        record "WARN" "Model not visible in /api/tags (may still work)"
    fi
}

test_aiperf() {
    print_header "5. AIPERF AVAILABILITY"

    local aiperf_bin=""

    if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
        aiperf_bin="$VENV_DIR/bin/aiperf"
        record "PASS" "AIPerf found in venv: $VENV_DIR"
    elif command_exists aiperf; then
        aiperf_bin="aiperf"
        record "PASS" "AIPerf found in PATH"
    else
        record "WARN" "AIPerf not found (run setup script with --with-aiperf or install manually)"
        return
    fi

    local ver
    ver=$("$aiperf_bin" --version 2>/dev/null || echo "unknown")
    record "PASS" "AIPerf version: $ver"
}

run_light_benchmark() {
    if $QUICK_MODE; then
        info "Skipping benchmark (--quick)"
        return
    fi

    if ! $RUN_BENCHMARK; then
        info "Benchmark skipped (use --with-benchmark to run a light test)"
        return
    fi

    print_header "6. LIGHT END-TO-END AIPERF BENCHMARK"

    local aiperf_bin=""
    if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
        aiperf_bin="$VENV_DIR/bin/aiperf"
    elif command_exists aiperf; then
        aiperf_bin="aiperf"
    else
        record "FAIL" "Cannot run benchmark: AIPerf not found"
        return
    fi

    log "Running minimal benchmark (3 requests) against $TARGET_MODEL ..."
    echo ""

    local benchmark_cmd=(
        "$aiperf_bin" profile
        --model "$TARGET_MODEL"
        --streaming
        --endpoint-type chat
        --tokenizer "$TOKENIZER"
        --url http://localhost:11434
        --request-count 3
        --concurrency 1
    )

    if $VERBOSE; then
        echo "Command: ${benchmark_cmd[*]}"
        echo ""
    fi

    if "${benchmark_cmd[@]}" 2>&1; then
        record "PASS" "Light AIPerf benchmark completed successfully"
    else
        record "FAIL" "AIPerf benchmark failed (see output above)"
    fi
}

# =============================================================================
# REPORT GENERATION
# =============================================================================

generate_report() {
    local end_time duration
    end_time=$(date +%s)
    duration=$(( end_time - START_TIME ))

    local report_file="$HOME/aiperf-validation-report-$(date +%Y%m%d-%H%M%S).txt"

    {
        echo "Ollama + AIPerf Post-Installation Validation Report"
        echo "Generated : $(date)"
        echo "Hostname  : $(hostname)"
        echo "User      : $USER"
        echo "Duration  : ${duration}s"
        echo "Target Model : $TARGET_MODEL"
        echo ""
        echo "=== SUMMARY ==="
        echo "Passed : $PASSED"
        echo "Warned : $WARNED"
        echo "Failed : $FAILED"
        echo ""

        echo "=== DETAILED RESULTS ==="
        for line in "${RESULTS[@]}"; do
            IFS='|' read -r status msg <<< "$line"
            printf "%-6s %s\n" "[$status]" "$msg"
        done
        echo ""

        echo "=== COMPONENT VERSIONS ==="
        echo "Docker : $(docker --version 2>/dev/null || echo 'N/A')"
        echo "Ollama : $(ollama --version 2>/dev/null || echo 'N/A')"
        if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf : $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'N/A')"
        elif command_exists aiperf; then
            echo "AIPerf : $(aiperf --version 2>/dev/null || echo 'N/A')"
        fi
        echo ""

        echo "=== SERVICE STATUS ==="
        systemctl status ollama --no-pager 2>/dev/null | head -6 || true
        echo ""

        echo "=== MODEL LIST ==="
        ollama list 2>/dev/null || echo "Failed to list models"
        echo ""

        echo "=== RECOMMENDATIONS ==="
        if (( FAILED > 0 )); then
            echo "• There are failures. Review the output above."
            if [[ "${ENGINE:-ollama}" == "vllm" ]]; then
                echo "• Common fixes: re-run the setup (with --with-vllm if on mac) or start vllm serve and use --engine vllm"
            else
                echo "• Common fixes: re-run the setup script or 'ollama pull $TARGET_MODEL'"
            fi
        elif (( WARNED > 0 )); then
            echo "• Some warnings exist but the stack should be usable."
        else
            echo "• Environment looks healthy."
        fi

        if $RUN_BENCHMARK && (( FAILED == 0 )); then
            echo ""
            echo "• Full benchmark example:"
            echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
            echo "      --tokenizer $TOKENIZER --url http://localhost:11434 --request-count 10"
            echo "  # For Qwen3.6-35B-A3B (qwen3.6:35b): use TOKENIZER=Qwen/Qwen3.6-35B-A3B"
            echo "  # Add --use-server-token-count if tokenizer fails to load"
        fi

        echo ""
        echo "=== END OF REPORT ==="
    } | tee "$report_file"

    echo ""
    echo -e "${BOLD}Report saved to:${NC} $report_file"
}

# =============================================================================
# MAIN
# =============================================================================

main() {
    print_header "Post-Installation Validation for Ollama + AIPerf"

    log "Target model : $TARGET_MODEL"
    log "Benchmark    : $(if $RUN_BENCHMARK && ! $QUICK_MODE; then echo 'ENABLED'; else echo 'DISABLED'; fi)"

    test_environment
    test_docker
    test_ollama_service
    test_model
    test_aiperf
    run_light_benchmark

    echo ""
    print_header "VALIDATION SUMMARY"

    echo -e "  ${GREEN}Passed${NC}: $PASSED    ${YELLOW}Warned${NC}: $WARNED    ${RED}Failed${NC}: $FAILED"

    generate_report

    echo ""
    if (( FAILED > 0 )); then
        echo -e "${RED}Validation completed with failures.${NC}"
        exit 1
    elif (( WARNED > 0 )); then
        echo -e "${YELLOW}Validation completed with warnings.${NC}"
        exit 2
    else
        echo -e "${GREEN}All critical checks passed. Environment is ready.${NC}"
        exit 0
    fi
}

main "$@"
