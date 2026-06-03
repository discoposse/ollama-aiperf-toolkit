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

# Engine selection: ollama (default, port 11434) or vllm (port 8000 + /v1 path for OpenAI compat)
# Use --engine vllm or ENGINE=vllm env. vLLM gives more tuning options for aiperf.
ENGINE="${ENGINE:-ollama}"
VLLM_VENV="${VLLM_VENV:-$HOME/.venv-vllm-metal}"
LMCACHE_VENV="${LMCACHE_VENV:-$HOME/.venv-lmcache}"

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
            ENGINE="$2"
            shift 2
            ;;
        -h|--help)
            cat <<EOF
Usage: $SCRIPT_NAME [options]

macOS post-install validation for Ollama + Docker Desktop + AIPerf.

Options:
  --with-benchmark, -b    Run a small end-to-end AIPerf benchmark (3 requests)
  --quick, -q             Skip the benchmark even if --with-benchmark is set
  --verbose, -v           Show more detailed output
  --engine <ollama|vllm>  Select inference engine for checks/bench (default: ollama; vllm uses :8000/v1)
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Model to validate (default: granite4:350m). For vLLM prefer HF repo IDs.
  VENV_DIR=...            Path to AIPerf venv (default: ~/venv)
  ENGINE=...              ollama or vllm
  VLLM_VENV=...           Path to vllm-metal venv (default: ~/.venv-vllm-metal)

Examples:
  ./validate-ollama-aiperf-macos.sh
  ./validate-ollama-aiperf-macos.sh --with-benchmark
  TARGET_MODEL="qwen2.5:3b" ./validate-ollama-aiperf-macos.sh -b
  ENGINE=vllm ./validate-ollama-aiperf-macos.sh --with-benchmark   # after starting 'vllm serve ...'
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

test_inference_service() {
    if [[ "$ENGINE" == "vllm" ]]; then
        print_header "3. VLLM (Metal on macOS + OpenAI-compatible API)"

        local vllm_bin=""
        if [[ -x "$VLLM_VENV/bin/vllm" ]]; then
            vllm_bin="$VLLM_VENV/bin/vllm"
        elif command_exists vllm; then
            vllm_bin="vllm"
        fi

        if [[ -n "$vllm_bin" ]]; then
            record "PASS" "vLLM CLI available"
            if $VERBOSE; then
                "$vllm_bin" --version 2>/dev/null | head -1 || true
            fi
        else
            record "WARN" "vLLM CLI not found in PATH or $VLLM_VENV (start server with its venv activated)"
        fi

        # vLLM server process check (rough; looks for serve or the venv's python running vllm)
        if pgrep -f 'vllm serve' >/dev/null 2>&1 || pgrep -f 'vllm.entrypoints' >/dev/null 2>&1 || pgrep -f "$VLLM_VENV.*vllm" >/dev/null 2>&1; then
            record "PASS" "vLLM server process detected"
        else
            record "WARN" "No obvious 'vllm serve' process (may be running under python; check manually)"
        fi

        # OpenAI compat health / models
        local health
        health=$(curl -s --max-time 6 http://localhost:8000/health 2>/dev/null || echo "")
        if [[ -n "$health" ]]; then
            record "PASS" "vLLM health endpoint responding on :8000"
        fi

        local models_json
        models_json=$(curl -s --max-time 6 http://localhost:8000/v1/models 2>/dev/null || echo "FAILED")
        if [[ "$models_json" == *'"object":"list"'* || "$models_json" == *'"data"'* ]]; then
            record "PASS" "vLLM /v1/models (OpenAI compat) responding on localhost:8000/v1"
            if $VERBOSE; then echo "    $models_json" | head -c 200; echo; fi
        else
            record "WARN" "vLLM API not responding on http://localhost:8000/v1 (start: source $VLLM_VENV/bin/activate && vllm serve <model> --port 8000)"
        fi

        # LMCache detection (if the venv from setup exists)
        if [[ -x "$LMCACHE_VENV/bin/python" ]]; then
            if "$LMCACHE_VENV/bin/python" -c 'import lmcache; print("ok")' >/dev/null 2>&1; then
                record "PASS" "LMCache importable from $LMCACHE_VENV (version $( "$LMCACHE_VENV/bin/python" -c 'import lmcache; print(getattr(lmcache,"__version__","?"))' 2>/dev/null || echo ? ))"
            else
                record "WARN" "LMCache venv exists but import failed (may be cli-only or incomplete install)"
            fi
        elif command_exists lmcache; then
            record "PASS" "LMCache CLI available in PATH"
        fi
        return
    fi

    # default: ollama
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

    if [[ "$ENGINE" == "vllm" ]]; then
        # vLLM uses OpenAI /v1/models ; model name is usually the HF id used at serve time
        local models_json
        models_json=$(curl -s --max-time 6 http://localhost:8000/v1/models 2>/dev/null || echo "")
        if [[ -z "$models_json" || "$models_json" == "FAILED" ]]; then
            record "WARN" "Could not list vLLM models (is 'vllm serve' running on :8000?)"
            return
        fi

        if echo "$models_json" | grep -qi "$TARGET_MODEL\|$(basename "$TARGET_MODEL")"; then
            record "PASS" "Target model '$TARGET_MODEL' visible via vLLM /v1/models"
        else
            record "WARN" "Target model '$TARGET_MODEL' not obviously listed in /v1/models (may still be loadable; vLLM model id may differ slightly from HF path)"
            if $VERBOSE; then
                echo "    Raw: ${models_json:0:300}..."
            fi
        fi
        return
    fi

    # ollama path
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

    local url="http://localhost:11434"
    if [[ "$ENGINE" == "vllm" ]]; then
        url="http://localhost:8000/v1"
    fi

    local benchmark_cmd=(
        "$aiperf_bin" profile
        --model "$TARGET_MODEL"
        --streaming
        --endpoint-type chat
        --tokenizer "$TOKENIZER"
        --url "$url"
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
        echo "Ollama/vLLM + AIPerf Post-Installation Validation Report (macOS)  [engine=$ENGINE]"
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
        if [[ "$ENGINE" == "vllm" ]]; then
            if [[ -x "$VLLM_VENV/bin/python" ]]; then
                vllm_ver=$("$VLLM_VENV/bin/python" -c '
import sys
try:
    import vllm
    print(getattr(vllm, "__version__", "unknown"))
except Exception:
    print("N/A")
' 2>/dev/null || echo 'N/A')
                echo "vLLM   : $vllm_ver"
            else
                echo "vLLM   : N/A (activate $VLLM_VENV to check)"
            fi
        else
            echo "Ollama : $(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^/v/' || echo 'N/A')"
        fi
        # LMCache (if venv or CLI present)
        if [[ -x "$LMCACHE_VENV/bin/python" ]]; then
            lm_ver=$("$LMCACHE_VENV/bin/python" -c '
try:
    import lmcache
    print(getattr(lmcache, "__version__", "unknown"))
except Exception:
    print("N/A (or cli-only)")
' 2>/dev/null || echo 'N/A')
            echo "LMCache: $lm_ver (venv $LMCACHE_VENV)"
        elif command_exists lmcache; then
            echo "LMCache: CLI in PATH"
        fi
        if [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf : $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'N/A')"
        elif command_exists aiperf; then
            echo "AIPerf : $(aiperf --version 2>/dev/null || echo 'N/A')"
        fi
        echo ""

        if [[ "$ENGINE" == "vllm" ]]; then
            echo "=== VLLM RUNTIME (macOS Metal) ==="
            echo "vLLM venv: $VLLM_VENV"
            echo "vLLM process (serve): $( pgrep -f 'vllm serve' >/dev/null 2>&1 || pgrep -f 'vllm.entrypoints' >/dev/null 2>&1 || pgrep -f "$VLLM_VENV.*vllm" >/dev/null 2>&1 && echo 'yes' || echo 'no' )"
            echo "vLLM /v1/models (head):"
            curl -s --max-time 3 http://localhost:8000/v1/models 2>/dev/null | head -c 400 || echo "  (not responding; is vllm serve running?)"
            echo ""
            if [[ -x "$LMCACHE_VENV/bin/python" ]]; then
                echo "LMCache venv: $LMCACHE_VENV (import: $( "$LMCACHE_VENV/bin/python" -c 'import lmcache; print("ok")' 2>/dev/null || echo "fail" ))"
            fi
        else
            echo "=== OLLAMA RUNTIME (macOS) ==="
            echo "Ollama.app in /Applications : $( [[ -d /Applications/Ollama.app ]] && echo 'yes' || echo 'no' )"
            echo "Ollama process running      : $( pgrep -x Ollama >/dev/null 2>&1 && echo 'yes' || echo 'no' )"
            echo "Ollama list output (head):"
            ollama list 2>/dev/null | head -10 || echo "  (ollama list failed)"
            echo ""
        fi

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
                # Only suggest based on actual FAIL lines
                local suggested_docker=false
                for r in "${RESULTS[@]}"; do
                    if [[ "$r" == FAIL*Docker* || "$r" == FAIL*daemon* || "$r" == FAIL*hello-world* ]]; then suggested_docker=true; fi
                done

                local suggested_vllm=false
                local suggested_ollama=false
                if [[ "$ENGINE" == "vllm" ]]; then
                    for r in "${RESULTS[@]}"; do
                        if [[ "$r" == FAIL*vLLM* || "$r" == FAIL*API*not*responding* || "$r" == FAIL*models* || "$r" == FAIL*vllm*serve* ]]; then suggested_vllm=true; fi
                    done
                else
                    for r in "${RESULTS[@]}"; do
                        if [[ "$r" == FAIL*Ollama* || "$r" == FAIL*API*responding* ]]; then suggested_ollama=true; fi
                    done
                fi

                if $suggested_docker || $suggested_vllm || $suggested_ollama; then
                    echo "• Common fixes for the environment:"
                    if $suggested_docker; then
                        echo "    - Open Docker Desktop and wait for the engine (whale) to be running"
                    fi
                    if $suggested_vllm; then
                        echo "    - Activate the vLLM Metal venv and start the server:"
                        echo "        source $VLLM_VENV/bin/activate && vllm serve <hf-model> --port 8000"
                        echo "      (Use a supported HF model ID for vllm-metal, e.g. Qwen/Qwen2.5-7B-Instruct or ibm-granite/granite-4.0-micro)"
                        echo "    - Then re-run: ./validate-ollama-aiperf-macos.sh --engine vllm --with-benchmark"
                    fi
                    if $suggested_ollama; then
                        echo "    - Open Ollama from Applications (or run 'ollama serve' in a terminal)"
                        echo "    - Re-run: ollama pull $TARGET_MODEL"
                    fi
                    echo "    - Re-run the macOS setup script (add --with-vllm --with-lmcache as needed)"
                fi
            fi
        elif (( WARNED > 0 )); then
            echo "• Some warnings exist but the stack should be usable."
            # Special case for AIPerf warning when benchmark was not requested
            if [[ " ${RESULTS[*]} " == *"AIPerf not found"* ]] && ! $RUN_BENCHMARK; then
                echo "  (AIPerf warning is expected if you did not pass --with-aiperf to the setup script.)"
            fi
            # vLLM server not running is a common/expected warning (not a setup failure)
            local vllm_server_warn=false
            if [[ "$ENGINE" == "vllm" ]]; then
                for r in "${RESULTS[@]}"; do
                    case "$r" in
                        WARN*vLLM*API*) vllm_server_warn=true ;;
                        WARN*"Could not list vLLM models"*) vllm_server_warn=true ;;
                        WARN*"No obvious"*serve*) vllm_server_warn=true ;;
                    esac
                done
            fi
            if $vllm_server_warn; then
                echo "• vLLM server not detected (this is expected until you start it):"
                echo "    source $VLLM_VENV/bin/activate && vllm serve <hf-model> --port 8000"
                echo "  (Use a HF repo ID e.g. ibm-granite/granite-4.0-micro or Qwen/Qwen2.5-7B-Instruct)"
                echo "  Then re-run this validate with --engine vllm to fully check the vLLM stack."
            fi
        else
            echo "• Environment looks healthy for AIPerf on macOS."
        fi

        if $RUN_BENCHMARK && (( FAILED == 0 )); then
            echo ""
            echo "• Full benchmark example:"
            local bench_url="http://localhost:11434"
            if [[ "$ENGINE" == "vllm" ]]; then bench_url="http://localhost:8000/v1"; fi
            echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
            echo "      --tokenizer $TOKENIZER --url $bench_url --request-count 10"
            echo "  # For Qwen3.6-35B-A3B (qwen3.6:35b): use TOKENIZER=Qwen/Qwen3.6-35B-A3B"
            echo "  # Add --use-server-token-count if tokenizer fails to load"
            if [[ "$ENGINE" == "vllm" ]]; then
                echo "  # vLLM was used; make sure server is up: source $VLLM_VENV/bin/activate && vllm serve ..."
            fi
        fi

        echo ""
        echo "• macOS tips:"
        if [[ "$ENGINE" == "vllm" ]]; then
            echo "  - vLLM Metal server must be running (separate from Ollama)."
            echo "  - Activate its venv before 'vllm serve' or using its CLI."
        else
            echo "  - Keep the Ollama menu bar app running for best experience."
        fi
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
    print_header "Post-Installation Validation for Ollama/vLLM + AIPerf (macOS)"

    log "Target model : $TARGET_MODEL"
    log "Engine       : $ENGINE"
    log "Benchmark    : $(if $RUN_BENCHMARK && ! $QUICK_MODE; then echo 'ENABLED'; else echo 'DISABLED'; fi)"

    if [[ "$ENGINE" == "vllm" ]]; then
        if [[ -n "${VLLM_MODEL:-}" ]]; then
            TARGET_MODEL="$VLLM_MODEL"
            log "Target model (overridden by VLLM_MODEL): $TARGET_MODEL"
        fi
        # Many users start with ollama-style TARGET_MODEL; for vLLM prefer the HF repo ID
        if [[ "$TARGET_MODEL" != *"/"* ]]; then
            info "Note: For vLLM (especially with LMCache), TARGET_MODEL should be a Hugging Face repo ID (e.g. ibm-granite/granite-4.0-micro or Qwen/Qwen2.5-7B-Instruct)."
            info "      Override with: TARGET_MODEL=ibm-granite/granite-4.0-micro VLLM_MODEL=... ./validate... --engine vllm"
        fi
    fi

    # Quick platform guard
    if [[ "$(uname -s)" != "Darwin" ]]; then
        record "FAIL" "This validate script is for macOS only"
    fi

    test_environment
    test_docker
    test_inference_service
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
