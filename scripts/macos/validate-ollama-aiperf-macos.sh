#!/bin/bash
#
# validate-ollama-aiperf-macos.sh
#
# Post-Installation Validation / Smoke Test Script — macOS Edition
#
# Purpose:
#   Run after `setup-ollama-aiperf-macos.sh` (or any manual deployment) to verify
#   that the full stack is healthy and ready for AIPerf benchmarking on macOS.
#
#   This script performs:
#     - Environment checks (no Linux group assumptions)
#     - Docker Desktop functionality test
#     - Ollama.app + CLI + API health (uses process checks instead of systemd)
#     - Model presence verification
#     - Optional light end-to-end AIPerf benchmark
#     - Generates a clear validation report tailored for macOS
#
# Usage:
#   ./validate-ollama-aiperf-macos.sh
#   ./validate-ollama-aiperf-macos.sh --with-benchmark
#   ./validate-ollama-aiperf-macos.sh --quick
#   TARGET_MODEL="llama3.2:3b" ./validate-ollama-aiperf-macos.sh --with-benchmark
#
# Exit codes:
#   0 = All critical checks passed
#   1 = One or more critical failures
#   2 = Warnings only (non-critical issues)
#
# macOS notes:
#   - No 'docker' or 'ollama' user groups are required (Docker Desktop + Ollama.app handle access)
#   - Ollama runs via the macOS app (or `ollama serve`)
#   - Docker requires Docker Desktop app/engine to be running

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================
TARGET_MODEL="${TARGET_MODEL:-granite4:350m}"
TOKENIZER="${TOKENIZER:-ibm-granite/granite-4.0-micro}"
# For Qwen models override with e.g. "Qwen/Qwen2.5-7B-Instruct" or "Qwen/Qwen3.6-35B-A3B"
# (must be a valid Hugging Face tokenizer repo. Use --use-server-token-count if it fails)
VENV_DIR="${VENV_DIR:-$HOME/venv}"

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
        -h|--help)
            cat <<EOF
Usage: $SCRIPT_NAME [options]

macOS post-install validation for Ollama + Docker Desktop + AIPerf.

Options:
  --with-benchmark, -b    Run a small end-to-end AIPerf benchmark (3 requests)
  --quick, -q             Skip the benchmark even if --with-benchmark is set
  --verbose, -v           Show more detailed output
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Model to validate (default: granite4:350m)
  VENV_DIR=...            Path to AIPerf venv (default: ~/venv)

Examples:
  ./validate-ollama-aiperf-macos.sh
  ./validate-ollama-aiperf-macos.sh --with-benchmark
  TARGET_MODEL="qwen2.5:3b" ./validate-ollama-aiperf-macos.sh -b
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
    print_header "1. ENVIRONMENT (macOS)"

    record "PASS" "Hostname: $(hostname)"
    record "PASS" "User: $USER"
    record "PASS" "Shell: $SHELL"
    record "PASS" "macOS: $(sw_vers -productVersion 2>/dev/null || echo 'unknown')"

    # On macOS we do not rely on 'docker'/'ollama' groups
    if groups "$USER" 2>/dev/null | grep -qw docker; then
        record "PASS" "User is in 'docker' group (uncommon but harmless on macOS)"
    else
        record "PASS" "User group check: 'docker' group not required on macOS (Docker Desktop manages access)"
    fi

    if groups "$USER" 2>/dev/null | grep -qw ollama; then
        record "PASS" "User is in 'ollama' group (uncommon but harmless on macOS)"
    else
        record "PASS" "User group check: 'ollama' group not required on macOS"
    fi
}

test_docker() {
    print_header "2. DOCKER DESKTOP HEALTH"

    if ! command_exists docker; then
        record "FAIL" "Docker binary not found (install Docker Desktop)"
        return
    fi

    local docker_ver
    docker_ver=$(docker --version 2>/dev/null || echo "unknown")
    record "PASS" "Docker present: $docker_ver"

    if docker info >/dev/null 2>&1; then
        record "PASS" "Docker daemon is responsive (Docker Desktop engine running)"
    else
        record "FAIL" "Docker daemon is not responding — open Docker Desktop and wait for engine to start"
    fi

    # Lightweight smoke test
    if docker run --rm hello-world >/dev/null 2>&1; then
        record "PASS" "Docker can run containers (hello-world)"
    else
        record "FAIL" "Docker failed to run hello-world container (check Docker Desktop status)"
    fi
}

test_ollama_service() {
    print_header "3. OLLAMA (macOS App + API)"

    if ! command_exists ollama; then
        record "FAIL" "Ollama binary not found in PATH"
        return
    fi

    local ollama_ver
    ollama_ver=$(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^/v/' || echo "unknown")
    record "PASS" "Ollama CLI: $ollama_ver"

    # Check for the macOS app process (preferred way Ollama runs on mac)
    if pgrep -x Ollama >/dev/null 2>&1 || pgrep -f "Ollama.app/Contents/MacOS/Ollama" >/dev/null 2>&1; then
        record "PASS" "Ollama.app process is running"
    else
        record "WARN" "Ollama.app process not detected (server may still respond via 'ollama serve' or recent launch)"
    fi

    # API version (this is the real test)
    local api_version
    api_version=$(curl -s --max-time 6 http://localhost:11434/api/version 2>/dev/null || echo "FAILED")
    if [[ "$api_version" == *"version"* ]]; then
        record "PASS" "Ollama API responding on localhost:11434"
        if $VERBOSE; then
            echo "    Response: $api_version"
        fi
    else
        record "FAIL" "Ollama API not responding on localhost:11434 (start Ollama.app or run 'ollama serve')"
    fi

    # Basic tags endpoint sanity
    local tags
    tags=$(curl -s --max-time 5 http://localhost:11434/api/tags 2>/dev/null || echo "")
    if [[ -n "$tags" && "$tags" != "FAILED" ]]; then
        record "PASS" "Ollama /api/tags endpoint reachable"
    else
        record "WARN" "Ollama /api/tags not returning data yet"
    fi
}

test_model() {
    print_header "4. MODEL AVAILABILITY"

    local models
    models=$(ollama list 2>/dev/null || echo "")

    if [[ -z "$models" ]]; then
        record "FAIL" "Could not list models (ollama list failed — is the server running?)"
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

    # Quick tags API cross-check
    local tags
    tags=$(curl -s --max-time 5 http://localhost:11434/api/tags 2>/dev/null || echo "")
    if echo "$tags" | grep -q "$TARGET_MODEL"; then
        record "PASS" "Model visible via API /api/tags"
    else
        record "WARN" "Model not visible in /api/tags (may still work, or pull is incomplete)"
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

    # Detect the Python interpreter backing aiperf (helps catch 3.14+ venvs created by accident)
    local aiperf_shebang py_bin pyver
    aiperf_shebang=$(head -1 "$aiperf_bin" 2>/dev/null || true)
    if [[ "$aiperf_shebang" == "#!"*python* ]]; then
        py_bin=${aiperf_shebang#\#\!}
        pyver=$("$py_bin" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "0.0")
        if [[ "$pyver" =~ ^3\.(1[0-3])$ ]]; then
            record "PASS" "AIPerf Python runtime: $pyver (compatible)"
        else
            record "WARN" "AIPerf Python runtime: $pyver — AIPerf officially requires 3.10–3.13; 3.14+ often crashes in cyclopts with 'ForwardRef' errors"
        fi
    fi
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

    local report_file="$HOME/aiperf-validation-report-macos-$(date +%Y%m%d-%H%M%S).txt"

    {
        echo "Ollama + AIPerf Post-Installation Validation Report (macOS)"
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
        echo "Docker : $(docker --version 2>/dev/null | head -1 || echo 'N/A')"
        echo "Ollama : $(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^/v/' || echo 'N/A')"
        if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf : $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'N/A')"
        elif command_exists aiperf; then
            echo "AIPerf : $(aiperf --version 2>/dev/null || echo 'N/A')"
        fi
        echo ""

        echo "=== OLLAMA RUNTIME (macOS) ==="
        echo "Ollama.app in /Applications : $( [[ -d /Applications/Ollama.app ]] && echo 'yes' || echo 'no' )"
        echo "Ollama process running      : $( pgrep -x Ollama >/dev/null 2>&1 && echo 'yes' || echo 'no' )"
        echo "Ollama list output (head):"
        ollama list 2>/dev/null | head -10 || echo "  (ollama list failed)"
        echo ""

        echo "=== RECOMMENDATIONS ==="
        if (( FAILED > 0 )); then
            echo "• There are failures. Review the output above."

            # Detect if this is purely an AIPerf installation issue (common when using --with-benchmark without --with-aiperf)
            local aiperf_related=true
            local other_failures=false
            for r in "${RESULTS[@]}"; do
                if [[ "$r" == FAIL* ]]; then
                    if [[ "$r" != *"AIPerf not found"* && "$r" != *"Cannot run benchmark: AIPerf not found"* ]]; then
                        other_failures=true
                        aiperf_related=false
                    fi
                fi
            done

            if $aiperf_related && ! $other_failures; then
                echo "• AIPerf is not installed (the only issue preventing the benchmark)."
                echo "  Recommended fixes:"
                echo "    • Best: Re-run the macOS setup with AIPerf support:"
                echo "        ./macos-aiperf-full-setup.sh --yes --with-aiperf"
                echo "        (or ./setup-ollama-aiperf-macos.sh --yes --with-aiperf)"
                echo "    • Manual (no full re-run needed):"
                echo "        python3 -m venv ~/venv"
                echo "        source ~/venv/bin/activate"
                echo "        pip install aiperf"
                echo "    • Then re-run this script with --with-benchmark (and the venv activated, or use the full path to aiperf)"
            else
                echo "• Common fixes for the environment:"
                # Only suggest Docker/Ollama fixes if those components actually had problems
                local suggested_docker=false
                local suggested_ollama=false
                for r in "${RESULTS[@]}"; do
                    if [[ "$r" == *"Docker"* || "$r" == *"daemon"* || "$r" == *"hello-world"* ]]; then suggested_docker=true; fi
                    if [[ "$r" == *"Ollama"* || "$r" == *"API responding"* || "$r" == *"model"* ]]; then suggested_ollama=true; fi
                done
                if $suggested_docker; then
                    echo "    - Open Docker Desktop and wait for the engine (whale) to be running"
                fi
                if $suggested_ollama; then
                    echo "    - Open Ollama from Applications (or run 'ollama serve' in a terminal)"
                    echo "    - Re-run: ollama pull $TARGET_MODEL"
                fi
                echo "    - Re-run the macOS setup script"
            fi
        elif (( WARNED > 0 )); then
            echo "• Some warnings exist but the stack should be usable."
            # Special case for AIPerf warning when benchmark was not requested
            if [[ " ${RESULTS[*]} " == *"AIPerf not found"* ]] && ! $RUN_BENCHMARK; then
                echo "  (AIPerf warning is expected if you did not pass --with-aiperf to the setup script.)"
            fi
        else
            echo "• Environment looks healthy for AIPerf on macOS."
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
        echo "• macOS tips:"
        echo "  - Keep the Ollama menu bar app running for best experience."
        echo "  - Docker Desktop must be running for any containerized workflows."
        echo "  - On Apple Silicon, performance is generally excellent with unified memory."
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
    print_header "Post-Installation Validation for Ollama + AIPerf (macOS)"

    log "Target model : $TARGET_MODEL"
    log "Benchmark    : $(if $RUN_BENCHMARK && ! $QUICK_MODE; then echo 'ENABLED'; else echo 'DISABLED'; fi)"

    # Quick platform guard
    if [[ "$(uname -s)" != "Darwin" ]]; then
        record "FAIL" "This validate script is for macOS only"
    fi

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
        echo -e "${GREEN}All critical checks passed. Environment is ready for AIPerf on macOS.${NC}"
        exit 0
    fi
}

main "$@"
