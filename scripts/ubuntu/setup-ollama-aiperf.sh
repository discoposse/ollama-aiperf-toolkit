#!/bin/bash
#
# setup-ollama-aiperf.sh
#
# Full deployment script for a clean, production-style Ollama + Docker + AIPerf environment
# on Ubuntu systems similar to this server (Ubuntu 24.04 x86_64).
#
# Features:
#   - Extensive pre-flight checks with clear PASS/WARN/FAIL reporting
#   - Safe removal of Snap Docker and Snap Ollama (with confirmation)
#   - Official Docker CE + Official Ollama (systemd) installation
#   - Automatic user group management
#   - Model pull + connectivity verification
#   - Optional full AIPerf venv setup
#   - Detailed final deployment report (can be saved)
#
# Usage examples:
#   ./setup-ollama-aiperf.sh
#   ./setup-ollama-aiperf.sh --yes --with-aiperf
#   ./setup-ollama-aiperf.sh --report-only          # Just run pre-checks and report
#   TARGET_MODEL="llama3.2:3b" ./setup-ollama-aiperf.sh --yes
#
# Recommended for machines with similar specs to this one (Ubuntu 24.04, x86_64, no GPU).
#

set -euo pipefail

# =============================================================================
# CONFIGURATION
# =============================================================================
TARGET_MODEL="${TARGET_MODEL:-granite4:350m}"
TOKENIZER="${TOKENIZER:-ibm-granite/granite-4.0-micro}"
# For Qwen models override with e.g. "Qwen/Qwen2.5-7B-Instruct" or "Qwen/Qwen3.6-35B-A3B"
# (must be a valid Hugging Face tokenizer repo; see HF model card. Use --use-server-token-count if it fails to load)
VENV_DIR="${VENV_DIR:-$HOME/venv}"
AIPERF_EXTRAS="${AIPERF_EXTRAS:-}"

# Minimum requirements (warnings will be shown if not met)
MIN_DISK_GB=20
MIN_RAM_GB=8
RECOMMENDED_UBUNTU_VERSIONS=("22.04" "24.04")

# =============================================================================
# INTERNAL STATE
# =============================================================================
SCRIPT_NAME=$(basename "$0")
NON_INTERACTIVE=false
SKIP_MODEL=false
INSTALL_AIPERF=false
REPORT_ONLY=false
FORCE=false
INSTALL_VLLM=false  # vLLM Linux support is via manual setup + ENGINE/URL for now
INSTALL_LMCACHE=false

CHECK_PASSED=0
CHECK_WARNED=0
CHECK_FAILED=0
declare -a CHECK_RESULTS=()

NEED_RELOGIN=false
START_TIME=$(date +%s)

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# =============================================================================
# HELPER FUNCTIONS
# =============================================================================

log()      { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success()  { echo -e "${GREEN}✓${NC} $*"; }
warn()     { echo -e "${YELLOW}⚠${NC} $*"; }
error()    { echo -e "${RED}✗${NC} $*" >&2; }
info()     { echo -e "${CYAN}→${NC} $*"; }

die() {
    error "$@"
    exit 1
}

print_header() {
    echo ""
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}$*${NC}"
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
}

record_check() {
    local status="$1"
    local message="$2"
    local detail="${3:-}"

    case "$status" in
        PASS) CHECK_PASSED=$((CHECK_PASSED + 1)); color=$GREEN ;;
        WARN) CHECK_WARNED=$((CHECK_WARNED + 1)); color=$YELLOW ;;
        FAIL) CHECK_FAILED=$((CHECK_FAILED + 1)); color=$RED ;;
        *)    color=$NC ;;
    esac

    CHECK_RESULTS+=("${status}|${message}|${detail}")
    printf "  [${color}%-4s${NC}] %s" "$status" "$message"
    [[ -n "$detail" ]] && printf " ${CYAN}(%s)${NC}" "$detail"
    echo ""
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

human_readable_size() {
    numfmt --to=iec-i --suffix=B --format="%.1f" "$1" 2>/dev/null || echo "${1}B"
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        -y|--yes|--assume-yes) NON_INTERACTIVE=true; shift ;;
        --skip-model)          SKIP_MODEL=true; shift ;;
        --with-aiperf)         INSTALL_AIPERF=true; shift ;;
        --with-vllm)           INSTALL_VLLM=true; shift ;;  # accepted for compatibility; Linux vLLM is manual (pip install vllm + ENGINE=vllm) for now
        --with-lmcache)        INSTALL_LMCACHE=true; shift ;;
        --report-only)         REPORT_ONLY=true; shift ;;
        --force)               FORCE=true; shift ;;
        -h|--help)
            cat <<EOF
Usage: $SCRIPT_NAME [options]

Options:
  -y, --yes            Non-interactive mode (auto-confirm)
  --skip-model         Do not pull the target model
  --with-aiperf        Create venv and install AIPerf
  --with-vllm        (placeholder) vLLM on Linux is manual for now; use ENGINE=vllm with validate/examples
  --with-lmcache     Install LMCache (pip install lmcache in venv; use with vLLM via kv-transfer-config or lmcache server). See https://docs.lmcache.ai
  --report-only        Run pre-flight checks and print report only (no changes)
  --force              Proceed even if some pre-checks fail
  -h, --help           Show this help

Environment variables:
  TARGET_MODEL=...     Override model to pull (default: granite4:350m)
  VENV_DIR=...         Override venv path for AIPerf

Examples:
  ./setup-ollama-aiperf.sh --yes --with-aiperf
  ./setup-ollama-aiperf.sh --yes --with-lmcache
  TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./setup-ollama-aiperf.sh --yes
EOF
            exit 0
            ;;
        *) die "Unknown option: $1" ;;
    esac
done

# =============================================================================
# PRE-FLIGHT CHECKS
# =============================================================================

run_preflight_checks() {
    print_header "PRE-FLIGHT CHECKS"

    CHECK_PASSED=0
    CHECK_WARNED=0
    CHECK_FAILED=0
    CHECK_RESULTS=()

    # --- System Identification ---
    log "Collecting system information..."

    local os_id os_version kernel arch
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        os_id="${ID:-unknown}"
        os_version="${VERSION_ID:-unknown}"
        record_check "PASS" "Operating System" "$PRETTY_NAME"
    else
        record_check "WARN" "Operating System" "Could not read /etc/os-release"
    fi

    kernel=$(uname -r)
    record_check "PASS" "Kernel" "$kernel"

    arch=$(uname -m)
    if [[ "$arch" == "x86_64" ]]; then
        record_check "PASS" "Architecture" "$arch"
    else
        record_check "WARN" "Architecture" "$arch (script optimized for x86_64)"
    fi

    # --- Ubuntu version check ---
    if [[ "${os_id:-}" == "ubuntu" ]]; then
        local major_minor="${os_version}"
        local supported=false
        for v in "${RECOMMENDED_UBUNTU_VERSIONS[@]}"; do
            if [[ "$major_minor" == "$v" ]]; then supported=true; fi
        done
        if $supported; then
            record_check "PASS" "Ubuntu Version" "$os_version (supported)"
        else
            record_check "WARN" "Ubuntu Version" "$os_version (not in recommended list)"
        fi
    fi

    # --- Resources ---
    local total_ram_kb free_disk_kb
    total_ram_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
    local total_ram_gb=$(( total_ram_kb / 1024 / 1024 ))
    if (( total_ram_gb >= MIN_RAM_GB )); then
        record_check "PASS" "Memory" "${total_ram_gb} GiB"
    else
        record_check "WARN" "Memory" "${total_ram_gb} GiB (recommended: ≥${MIN_RAM_GB} GiB)"
    fi

    free_disk_kb=$(df -k / | awk 'NR==2 {print $4}')
    local free_disk_gb=$(( free_disk_kb / 1024 / 1024 ))
    if (( free_disk_gb >= MIN_DISK_GB )); then
        record_check "PASS" "Free Disk Space (/)" "${free_disk_gb} GiB"
    else
        record_check "FAIL" "Free Disk Space (/)" "${free_disk_gb} GiB (need ≥${MIN_DISK_GB} GiB for models)"
    fi

    # --- Required tools ---
    if command_exists curl; then
        record_check "PASS" "curl" "$(curl --version | head -1 | awk '{print $1,$2}')"
    else
        record_check "FAIL" "curl" "Required for installations"
    fi

    if command_exists wget; then
        record_check "PASS" "wget" "available"
    else
        record_check "WARN" "wget" "Not installed (not critical)"
    fi

    # --- Network reachability ---
    if curl -fsSL --max-time 8 https://get.docker.com -o /dev/null 2>/dev/null; then
        record_check "PASS" "Docker install server" "reachable"
    else
        record_check "FAIL" "Docker install server" "unreachable"
    fi

    if curl -fsSL --max-time 8 https://ollama.com/install.sh -o /dev/null 2>/dev/null; then
        record_check "PASS" "Ollama install server" "reachable"
    else
        record_check "FAIL" "Ollama install server" "unreachable"
    fi

    # --- Conflicting software ---
    if snap list docker &>/dev/null; then
        record_check "WARN" "Snap Docker" "installed (will be removed)"
    else
        record_check "PASS" "Snap Docker" "not present"
    fi

    if snap list ollama &>/dev/null; then
        record_check "WARN" "Snap Ollama" "installed (will be removed)"
    else
        record_check "PASS" "Snap Ollama" "not present"
    fi

    # --- Port 11434 ---
    if ss -tlnp 2>/dev/null | grep -q ":11434"; then
        record_check "WARN" "Port 11434" "already in use"
    else
        record_check "PASS" "Port 11434" "available"
    fi

    # --- Current Docker status ---
    if command_exists docker; then
        local docker_path
        docker_path=$(which docker)
        if [[ "$docker_path" == /snap/* ]]; then
            record_check "WARN" "Current Docker" "Snap version at $docker_path"
        else
            local ver
            ver=$(docker --version 2>/dev/null || echo "unknown")
            record_check "PASS" "Current Docker" "$ver"
        fi
    else
        record_check "PASS" "Current Docker" "not installed"
    fi

    # --- Current Ollama status ---
    if command_exists ollama; then
        local ollama_path
        ollama_path=$(which ollama)
        if [[ "$ollama_path" == /snap/* || "$ollama_path" == /usr/bin/* ]]; then
            record_check "WARN" "Current Ollama" "non-standard location: $ollama_path"
        else
            record_check "PASS" "Current Ollama" "$($ollama_path --version 2>/dev/null || echo 'present')"
        fi
    else
        record_check "PASS" "Current Ollama" "not installed"
    fi

    # --- Sudo access ---
    if sudo -n true 2>/dev/null; then
        record_check "PASS" "Passwordless sudo" "available"
    else
        record_check "WARN" "Passwordless sudo" "will prompt for password"
    fi

    # --- GPU (informational) ---
    if command_exists nvidia-smi && nvidia-smi -L &>/dev/null; then
        record_check "PASS" "NVIDIA GPU" "$(nvidia-smi -L | head -1)"
    else
        record_check "PASS" "NVIDIA GPU" "Not detected (CPU-only mode)"
    fi

    echo ""
    echo -e "  Summary: ${GREEN}${CHECK_PASSED} passed${NC}, ${YELLOW}${CHECK_WARNED} warnings${NC}, ${RED}${CHECK_FAILED} failures${NC}"
}

print_check_summary() {
    if (( CHECK_FAILED > 0 )) && ! $FORCE; then
        echo ""
        error "One or more critical pre-flight checks failed."
        echo "Review the failures above. Use --force to proceed anyway."
        return 1
    fi
    return 0
}

# =============================================================================
# CONFIRMATION
# =============================================================================

show_planned_actions() {
    print_header "PLANNED ACTIONS"

    echo "  • Remove Snap Docker and Snap Ollama (if present)"
    echo "  • Install/ensure official Docker CE"
    echo "  • Install/ensure official Ollama (systemd service)"
    echo "  • Add current user to 'docker' and 'ollama' groups"
    if ! $SKIP_MODEL; then
        echo "  • Pull model: $TARGET_MODEL"
    fi
    if $INSTALL_AIPERF; then
        echo "  • Create Python venv at $VENV_DIR and install AIPerf"
    fi
    echo ""
}

confirm_proceed() {
    if $NON_INTERACTIVE || $REPORT_ONLY; then
        return 0
    fi
    if ! confirm "Proceed with the above actions?"; then
        die "Aborted by user."
    fi
}

# =============================================================================
# MAIN DEPLOYMENT PHASES
# =============================================================================

remove_snaps() {
    print_header "PHASE 1: Removing Conflicting Snap Packages"

    local removed=false

    if snap list docker &>/dev/null; then
        log "Removing Snap Docker..."
        docker rm -f ollama 2>/dev/null || true
        sudo pkill -9 -f 'ollama serve' 2>/dev/null || true
        sudo snap remove --purge docker || true
        removed=true
    fi

    if snap list ollama &>/dev/null; then
        log "Removing Snap Ollama..."
        sudo snap remove --purge ollama || true
        removed=true
    fi

    if $removed; then
        sudo rm -rf /var/snap/docker /var/snap/ollama ~/snap/docker ~/snap/ollama 2>/dev/null || true
        success "Snap packages removed"
    else
        success "No Snap packages to remove"
    fi
}

install_docker() {
    print_header "PHASE 2: Official Docker CE"

    if command_exists docker && ! which docker | grep -q /snap/; then
        success "Official Docker already present: $(docker --version)"
        return
    fi

    log "Installing official Docker CE..."
    curl -fsSL https://get.docker.com | sh

    if ! command_exists docker || which docker | grep -q /snap/; then
        die "Docker installation did not produce a working official binary"
    fi

    success "Docker installed: $(docker --version)"
    NEED_RELOGIN=true
}

configure_docker_group() {
    if ! groups "$USER" | grep -qw docker; then
        log "Adding $USER to docker group..."
        sudo usermod -aG docker "$USER"
        NEED_RELOGIN=true
        success "Added to docker group"
    else
        success "Already in docker group"
    fi
}

install_ollama() {
    print_header "PHASE 3: Official Ollama"

    if [[ -x /usr/local/bin/ollama ]]; then
        success "Official Ollama already installed"
        /usr/local/bin/ollama --version || true
    else
        log "Installing official Ollama..."
        curl -fsSL https://ollama.com/install.sh | sh
        success "Ollama installed"
    fi

    # Ensure service
    if ! systemctl is-active --quiet ollama 2>/dev/null; then
        log "Enabling and starting ollama service..."
        sudo systemctl enable --now ollama
    fi
    success "Ollama service: $(systemctl is-active ollama 2>/dev/null || echo 'status unknown')"

    # Add user to ollama group
    if ! groups "$USER" | grep -qw ollama; then
        log "Adding $USER to ollama group..."
        sudo usermod -aG ollama "$USER"
        NEED_RELOGIN=true
        success "Added to ollama group"
    else
        success "Already in ollama group"
    fi
}

pull_model() {
    if $SKIP_MODEL; then
        log "Skipping model pull (--skip-model)"
        return
    fi

    print_header "PHASE 4: Pulling Model"

    log "Pulling $TARGET_MODEL (this may take several minutes)..."

    if groups "$USER" | grep -qw ollama; then
        ollama pull "$TARGET_MODEL"
    else
        warn "ollama group not active in this shell. Using sudo..."
        sudo ollama pull "$TARGET_MODEL"
    fi

    success "Model ready"
}

install_lmcache_linux() {
    print_header "PHASE 4.5: LMCache (Linux / CUDA recommended)"

    # LMCache full install for vLLM integration. Requires compatible CUDA, Python, vLLM.
    # See https://docs.lmcache.ai/getting_started/installation.html
    # We install into the AIPerf venv if present, else create one, or use current python.
    # Also support Docker image pull.

    local target_venv="$VENV_DIR"
    if [[ ! -d "$target_venv" ]]; then
        target_venv="$HOME/.venv-lmcache"
    fi

    if [[ -d "$target_venv" ]] && "$target_venv/bin/python" -c 'import lmcache; print("already")' 2>/dev/null | grep -q already; then
        success "LMCache already installed in $target_venv"
        return
    fi

    log "Installing LMCache (full) for Linux. This may require CUDA 12.x+ and matching torch/vLLM."
    log "If you prefer Docker: docker pull lmcache/vllm-openai (or cu129 variant)"

    local py
    if [[ -d "$target_venv" ]]; then
        py="$target_venv/bin/python"
    else
        log "Creating venv at $target_venv"
        python3 -m venv "$target_venv"
        py="$target_venv/bin/python"
    fi

    "$py" -m pip install --upgrade pip --quiet
    # Use uv if available for speed, else pip. Follow stable CUDA 13 example but adapt.
    if command -v uv >/dev/null 2>&1; then
        # uv may be outside venv; use python -m
        "$py" -m pip install lmcache || warn "lmcache pip install had issues; check CUDA/torch compat"
    else
        "$py" -m pip install lmcache --quiet || warn "Install may need --extra-index or source for specific CUDA"
    fi

    if "$target_venv/bin/python" -c 'import lmcache; print("LMCache import OK")' 2>/dev/null; then
        success "LMCache installed in $target_venv"
        info "Usage with vLLM: see MP mode in https://docs.lmcache.ai/getting_started/quickstart.html"
        info "Typical: lmcache server & ; vllm serve <model> --kv-transfer-config '{\"kv_connector\":\"LMCacheMPConnector\",\"kv_role\":\"kv_both\"}' "
    else
        warn "LMCache import test failed (may need specific CUDA wheel or source build)."
    fi
}

setup_aiperf() {
    if ! $INSTALL_AIPERF; then
        return
    fi

    print_header "PHASE 5: AIPerf Environment"

    if [[ ! -d "$VENV_DIR" ]]; then
        log "Creating Python venv..."
        python3 -m venv "$VENV_DIR"
    fi

    # shellcheck disable=SC1091
    source "$VENV_DIR/bin/activate"

    log "Installing/Upgrading AIPerf..."
    # Use python -m pip for robustness inside venv; --no-cache-dir avoids
    # "Cache entry deserialization failed" warnings (common with mixed
    # Python/pip cache states or newer pip versions).
    python -m pip install --upgrade pip --quiet --no-cache-dir
    if [[ -n "$AIPERF_EXTRAS" ]]; then
        python -m pip install "aiperf[$AIPERF_EXTRAS]" --quiet --no-cache-dir
    else
        python -m pip install aiperf --quiet --no-cache-dir
    fi

    success "AIPerf installed: $(aiperf --version)"
    deactivate || true
}

# =============================================================================
# FINAL REPORT
# =============================================================================

generate_deployment_report() {
    local end_time duration
    end_time=$(date +%s)
    duration=$(( end_time - START_TIME ))

    local report_file="$HOME/aiperf-deployment-report-$(date +%Y%m%d-%H%M%S).txt"

    print_header "DEPLOYMENT REPORT"

    {
        echo "AIPerf + Ollama Deployment Report"
        echo "Generated: $(date)"
        echo "Hostname: $(hostname)"
        echo "Duration: ${duration}s"
        echo ""
        echo "=== SYSTEM ==="
        uname -a
        echo ""
        cat /etc/os-release 2>/dev/null || true
        echo ""
        echo "=== INSTALLED COMPONENTS ==="
        echo "Docker:   $(docker --version 2>/dev/null || echo 'not found')"
        echo "Ollama:   $(/usr/local/bin/ollama --version 2>/dev/null || echo 'not found')"
        if $INSTALL_AIPERF && [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf:   $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'installed')"
        fi
        echo ""
        echo "=== SERVICES ==="
        systemctl status ollama --no-pager 2>/dev/null | head -8 || true
        echo ""
        echo "=== MODEL STATUS ==="
        ollama list 2>/dev/null || echo "ollama list failed"
        echo ""
        echo "=== CONNECTIVITY ==="
        echo "Ollama API version:"
        curl -s http://localhost:11434/api/version || echo "FAILED"
        echo ""
        echo "Ollama tags (first model):"
        curl -s http://localhost:11434/api/tags | head -c 300 || echo "FAILED"
        echo ""
        echo "=== USER GROUPS ==="
        groups "$USER"
        echo ""
        echo "=== RECOMMENDATIONS ==="
        if $NEED_RELOGIN; then
            echo "• Log out and log back in (or run 'newgrp docker && newgrp ollama')"
            echo "  so that docker and ollama commands work without sudo."
        fi
        echo "• Example AIPerf command:"
        echo "  # For Qwen models (e.g. qwen3.6:35b) use the exact HF tokenizer ID:"
        echo "  #   TOKENIZER=Qwen/Qwen3.6-35B-A3B"
        echo "  # If tokenizer load fails (misspelled name, private repo, etc.):"
        echo "  #   append --use-server-token-count (uses server token counts, no synthetic prompts)"
        echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
        echo "      --tokenizer $TOKENIZER --url http://localhost:11434 --request-count 10"
        echo ""
        echo "=== END OF REPORT ==="
    } | tee "$report_file"

    echo ""
    success "Report saved to: $report_file"
}

# =============================================================================
# MAIN
# =============================================================================

main() {
    print_header "Ollama + Docker + AIPerf Full Deployment"
    log "Target model: $TARGET_MODEL"
    log "Mode: $(if $REPORT_ONLY; then echo "REPORT ONLY"; elif $NON_INTERACTIVE; then echo "NON-INTERACTIVE"; else echo "INTERACTIVE"; fi)"

    run_preflight_checks

    if ! print_check_summary; then
        if ! $FORCE; then
            exit 1
        fi
        warn "--force used. Continuing despite failures."
    fi

    if $REPORT_ONLY; then
        echo ""
        success "Pre-flight checks complete. No changes made (--report-only)."
        return 0
    fi

    show_planned_actions
    confirm_proceed

    remove_snaps
    install_docker
    configure_docker_group
    install_ollama
    pull_model
    if $INSTALL_LMCACHE; then
        install_lmcache_linux
    fi
    setup_aiperf

    generate_deployment_report

    echo ""
    success "Deployment completed in $(( $(date +%s) - START_TIME )) seconds."
    echo ""
    warn "If you were added to new groups, log out and back in for full effect."
}

main "$@"
