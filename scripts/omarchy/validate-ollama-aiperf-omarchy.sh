#!/bin/bash
#
# validate-ollama-aiperf-omarchy.sh
#
# Post-Installation Validation Script — Omarchy Linux Edition
#
# Tailored for Omarchy (Arch Linux + Hyprland) and other Arch-based systems.
#
# Features:
#   - Omarchy detection and awareness
#   - Docker + Ollama + AIPerf health checks
#   - Model verification
#   - Optional light end-to-end benchmark
#   - Omarchy-friendly final report with update recommendations
#
# Usage:
#   ./validate-ollama-aiperf-omarchy.sh
#   ./validate-ollama-aiperf-omarchy.sh --with-benchmark
#   ./validate-ollama-aiperf-omarchy.sh --quick
#   TARGET_MODEL="llama3.2:3b" ./validate-ollama-aiperf-omarchy.sh -b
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
PASSED=0
WARNED=0
FAILED=0
declare -a RESULTS=()

IS_OMARCHY=false
OMARCHY_VERSION=""
START_TIME=$(date +%s)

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

detect_omarchy() {
    if command_exists omarchy; then
        IS_OMARCHY=true
        OMARCHY_VERSION=$(omarchy --version 2>/dev/null || echo "installed")
        record "PASS" "Omarchy detected: $OMARCHY_VERSION"
    elif [[ -d "$HOME/.local/share/omarchy" ]] || [[ -f /etc/omarchy-release ]]; then
        IS_OMARCHY=true
        record "PASS" "Omarchy environment detected (via config)"
    else
        record "PASS" "Omarchy not detected (standard Arch assumed)"
    fi
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --with-benchmark|-b) RUN_BENCHMARK=true; shift ;;
        --quick|-q)          QUICK_MODE=true; shift ;;
        --verbose|-v)        VERBOSE=true; shift ;;
        --engine)            ENGINE="$2"; shift 2 ;;
        -h|--help)
            cat <<EOF
Omarchy-specific post-install validation for Ollama + AIPerf.

Usage: $(basename "$0") [options]

Options:
  --with-benchmark, -b    Run a small 3-request AIPerf benchmark
  --quick, -q             Skip benchmark even if requested
  --verbose, -v           More detailed output
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Model to validate (default: granite4:350m)
  VENV_DIR=...            AIPerf venv path (default: ~/venv)
EOF
            exit 0
            ;;
        *) echo "Unknown option: $1"; exit 1 ;;
    esac
done

# =============================================================================
# TEST FUNCTIONS
# =============================================================================

test_environment() {
    print_header "1. ENVIRONMENT & OMARCHY AWARENESS"

    detect_omarchy

    record "PASS" "User: $USER"
    record "PASS" "Hostname: $(hostname)"

    if groups "$USER" | grep -qw docker; then
        record "PASS" "User in 'docker' group"
    else
        record "FAIL" "User NOT in 'docker' group"
    fi

    if groups "$USER" | grep -qw ollama; then
        record "PASS" "User in 'ollama' group"
    else
        record "WARN" "User NOT in 'ollama' group"
    fi

    if [[ "$XDG_SESSION_TYPE" == "wayland" ]]; then
        record "PASS" "Running on Wayland (Hyprland likely)"
    else
        record "PASS" "Session type: ${XDG_SESSION_TYPE:-unknown}"
    fi
}

test_docker() {
    print_header "2. DOCKER HEALTH"

    if ! command_exists docker; then
        record "FAIL" "Docker not found"
        return
    fi

    record "PASS" "Docker: $(docker --version 2>/dev/null || echo 'present')"

    if docker info >/dev/null 2>&1; then
        record "PASS" "Docker daemon responsive"
    else
        record "FAIL" "Docker daemon not responding"
    fi

    if docker run --rm hello-world >/dev/null 2>&1; then
        record "PASS" "Docker container execution works"
    else
        record "FAIL" "Docker failed to run hello-world"
    fi
}

test_ollama() {
    print_header "3. OLLAMA SERVICE & API"

    if ! command_exists ollama; then
        record "FAIL" "Ollama binary not found"
        return
    fi

    record "PASS" "Ollama: $(ollama --version 2>/dev/null || 'present')"

    if systemctl is-active --quiet ollama 2>/dev/null; then
        record "PASS" "ollama systemd service active"
    else
        record "FAIL" "ollama service not active"
    fi

    local api_resp
    api_resp=$(curl -s --max-time 5 http://localhost:11434/api/version 2>/dev/null || echo "FAILED")
    if [[ "$api_resp" == *"version"* ]]; then
        record "PASS" "Ollama API responding on :11434"
        $VERBOSE && echo "    $api_resp"
    else
        record "FAIL" "Ollama API not responding"
    fi
}

test_model() {
    print_header "4. TARGET MODEL"

    if ! ollama list 2>/dev/null | grep -q "$TARGET_MODEL"; then
        record "FAIL" "Model '$TARGET_MODEL' not found"
        return
    fi

    record "PASS" "Model '$TARGET_MODEL' is installed"

    if curl -s --max-time 5 http://localhost:11434/api/tags | grep -q "$TARGET_MODEL"; then
        record "PASS" "Model visible via API"
    else
        record "WARN" "Model not listed in /api/tags"
    fi
}

test_aiperf() {
    print_header "5. AIPERF"

    local aiperf_cmd=""

    if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
        aiperf_cmd="$VENV_DIR/bin/aiperf"
        record "PASS" "AIPerf in venv"
    elif command_exists aiperf; then
        aiperf_cmd="aiperf"
        record "PASS" "AIPerf in PATH"
    else
        record "WARN" "AIPerf not installed"
        return
    fi

    record "PASS" "AIPerf version: $("$aiperf_cmd" --version 2>/dev/null || echo 'unknown')"
}

run_benchmark() {
    if $QUICK_MODE || ! $RUN_BENCHMARK; then
        info "Benchmark skipped"
        return
    fi

    print_header "6. LIGHT AIPERF BENCHMARK (Omarchy)"

    local aiperf_cmd=""
    if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
        aiperf_cmd="$VENV_DIR/bin/aiperf"
    elif command_exists aiperf; then
        aiperf_cmd="aiperf"
    else
        record "FAIL" "AIPerf not available for benchmark"
        return
    fi

    log "Running 3-request benchmark against $TARGET_MODEL..."

    if "$aiperf_cmd" profile \
        --model "$TARGET_MODEL" \
        --streaming \
        --endpoint-type chat \
        --tokenizer "$TOKENIZER" \
        --url http://localhost:11434 \
        --request-count 3 \
        --concurrency 1; then
        record "PASS" "Light benchmark completed successfully"
    else
        record "FAIL" "Benchmark failed"
    fi
}

# =============================================================================
# REPORT
# =============================================================================

generate_report() {
    local duration=$(( $(date +%s) - START_TIME ))
    local report_file="$HOME/aiperf-omarchy-validation-report-$(date +%Y%m%d-%H%M%S).txt"

    {
        echo "Omarchy Linux - Ollama + AIPerf Validation Report"
        echo "Generated : $(date)"
        echo "Hostname  : $(hostname)"
        echo "Duration  : ${duration}s"
        echo "Target    : $TARGET_MODEL"
        echo ""

        if $IS_OMARCHY; then
            echo "=== OMARCHY ENVIRONMENT ==="
            echo "Omarchy detected: Yes"
            echo "Version / Status: ${OMARCHY_VERSION:-unknown}"
            echo ""
        fi

        echo "=== SUMMARY ==="
        echo "Passed: $PASSED   Warned: $WARNED   Failed: $FAILED"
        echo ""

        echo "=== DETAILED RESULTS ==="
        for line in "${RESULTS[@]}"; do
            IFS='|' read -r st msg <<< "$line"
            printf "[%-4s] %s\n" "$st" "$msg"
        done
        echo ""

        echo "=== COMPONENT VERSIONS ==="
        echo "Docker : $(docker --version 2>/dev/null || echo N/A)"
        echo "Ollama : $(ollama --version 2>/dev/null || echo N/A)"
        echo ""

        if $IS_OMARCHY; then
            echo "=== OMARCHY RECOMMENDATIONS ==="
            echo "• After changes, consider updating Omarchy:"
            echo "    omarchy update"
            echo "  or use the menu (Super + Alt + Space → Update)"
            echo ""
        fi

        echo "=== NEXT STEPS ==="
        echo "Example full benchmark:"
        echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
        echo "      --tokenizer $TOKENIZER --url http://localhost:11434 --request-count 10"
        echo "  # For Qwen3.6-35B-A3B (qwen3.6:35b): use TOKENIZER=Qwen/Qwen3.6-35B-A3B"
        echo "  # Add --use-server-token-count if tokenizer fails to load"
        echo ""
    } | tee "$report_file"

    echo ""
    echo -e "${BOLD}Report saved to:${NC} $report_file"
}

# =============================================================================
# MAIN
# =============================================================================

main() {
    print_header "Post-Install Validation — Omarchy Edition"

    log "Target model: $TARGET_MODEL"
    log "Benchmark requested: $(if $RUN_BENCHMARK && ! $QUICK_MODE; then echo 'Yes'; else echo 'No'; fi)"

    test_environment
    test_docker
    test_ollama
    test_model
    test_aiperf
    run_benchmark

    echo ""
    print_header "VALIDATION SUMMARY"
    echo -e "  ${GREEN}Passed${NC}: $PASSED   ${YELLOW}Warned${NC}: $WARNED   ${RED}Failed${NC}: $FAILED"

    generate_report

    if (( FAILED > 0 )); then
        echo -e "\n${RED}Validation finished with failures.${NC}"
        exit 1
    elif (( WARNED > 0 )); then
        echo -e "\n${YELLOW}Validation finished with warnings.${NC}"
        exit 2
    else
        echo -e "\n${GREEN}All critical checks passed. Ready for AIPerf on Omarchy.${NC}"
        exit 0
    fi
}

main "$@"
