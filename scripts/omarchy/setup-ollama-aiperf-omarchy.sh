#!/bin/bash
#
# setup-ollama-aiperf-omarchy.sh
#
# Standalone deployment script for Omarchy Linux (Arch Linux + Hyprland)
# and other Arch-based systems.
#
# Purpose:
#   Prepare a clean, reliable Ollama + Docker environment for running AIPerf
#   on Omarchy / Arch Linux machines.
#
# Key differences from the Ubuntu version:
#   - Uses pacman instead of apt / convenience scripts for Docker
#   - Minimal / no Snap handling (Snaps are rare on Omarchy)
#   - Uses official Ollama install script (works excellently on Arch)
#   - Adjusted pre-flight checks for Arch Linux rolling release
#
# Usage:
#   ./setup-ollama-aiperf-omarchy.sh
#   ./setup-ollama-aiperf-omarchy.sh --yes --with-aiperf
#   TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./setup-ollama-aiperf-omarchy.sh --yes
#
#   Report only (dry run):
#   ./setup-ollama-aiperf-omarchy.sh --report-only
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

MIN_DISK_GB=20
MIN_RAM_GB=8

# =============================================================================
# STATE
# =============================================================================
SCRIPT_NAME=$(basename "$0")
NON_INTERACTIVE=false
SKIP_MODEL=false
INSTALL_AIPERF=false
REPORT_ONLY=false
FORCE=false
INSTALL_VLLM=false  # placeholder
INSTALL_LMCACHE=false

CHECK_PASSED=0
CHECK_WARNED=0
CHECK_FAILED=0
declare -a CHECK_RESULTS=()

NEED_RELOGIN=false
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

log()      { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success()  { echo -e "${GREEN}✓${NC} $*"; }
warn()     { echo -e "${YELLOW}⚠${NC} $*"; }
error()    { echo -e "${RED}✗${NC} $*" >&2; }
info()     { echo -e "${CYAN}→${NC} $*"; }

die() { error "$@"; exit 1; }

print_header() {
    echo ""
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}$*${NC}"
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
}

record_check() {
    local status="$1" message="$2" detail="${3:-}"
    case "$status" in
        PASS) CHECK_PASSED=$((CHECK_PASSED + 1)); color=$GREEN ;;
        WARN) CHECK_WARNED=$((CHECK_WARNED + 1)); color=$YELLOW ;;
        FAIL) CHECK_FAILED=$((CHECK_FAILED + 1)); color=$RED ;;
        *) color=$NC ;;
    esac
    CHECK_RESULTS+=("${status}|${message}|${detail}")
    printf "  [${color}%-4s${NC}] %s" "$status" "$message"
    [[ -n "$detail" ]] && printf " ${CYAN}(%s)${NC}" "$detail"
    echo ""
}

command_exists() { command -v "$1" >/dev/null 2>&1; }

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

INSTALL_TOOLS=false

while [[ $# -gt 0 ]]; do
    case $1 in
        -y|--yes) NON_INTERACTIVE=true; shift ;;
        --skip-model) SKIP_MODEL=true; shift ;;
        --with-aiperf) INSTALL_AIPERF=true; shift ;;
        --install-tools) INSTALL_TOOLS=true; shift ;;
        --with-vllm) INSTALL_VLLM=true; shift ;;  # placeholder (manual vLLM on Arch)
        --with-lmcache) INSTALL_LMCACHE=true; shift ;;
        --report-only) REPORT_ONLY=true; shift ;;
        --force) FORCE=true; shift ;;
        -h|--help)
            cat <<EOF
Omarchy / Arch Linux version of the Ollama + AIPerf deployment script.

Usage: $SCRIPT_NAME [options]

Options:
  -y, --yes           Non-interactive mode
  --skip-model        Skip pulling the target model
  --with-aiperf       Install AIPerf in a venv
  --install-tools     Install useful tools (btop, lazydocker, lazygit, nvtop)
  --with-lmcache      Install LMCache (pip; for vLLM KV cache; Linux CUDA focused)
  --report-only       Run pre-flight checks only (no changes)
  --force             Continue even with failed checks
  -h, --help          Show help

Environment variables:
  TARGET_MODEL=...    Model to install (default: granite4:350m)
EOF
            exit 0
            ;;
        *) die "Unknown option: $1" ;;
    esac
done

# =============================================================================
# PRE-FLIGHT CHECKS (Arch / Omarchy tuned)
# =============================================================================

run_preflight_checks() {
    print_header "PRE-FLIGHT CHECKS (Omarchy / Arch Linux)"

    CHECK_PASSED=0; CHECK_WARNED=0; CHECK_FAILED=0; CHECK_RESULTS=()

    # Omarchy Detection
    if command_exists omarchy; then
        local omv
        omv=$(omarchy --version 2>/dev/null || echo "present")
        record_check "PASS" "Omarchy Environment" "Detected ($omv)"
    elif [[ -d "$HOME/.local/share/omarchy" ]] || [[ -f /etc/omarchy-release ]]; then
        record_check "PASS" "Omarchy Environment" "Detected (via config/dotfiles)"
    else
        record_check "PASS" "Omarchy Environment" "Not detected (standard Arch)"
    fi

    # OS Detection
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        if [[ "${ID:-}" == "arch" || "${ID_LIKE:-}" == *"arch"* ]]; then
            record_check "PASS" "Base Distribution" "${PRETTY_NAME:-Arch Linux}"
        else
            record_check "WARN" "Base Distribution" "${PRETTY_NAME:-Unknown} (not Arch-based)"
        fi
    else
        record_check "WARN" "OS Detection" "Could not read /etc/os-release"
    fi

    local kernel arch
    kernel=$(uname -r)
    record_check "PASS" "Kernel" "$kernel"

    arch=$(uname -m)
    if [[ "$arch" == "x86_64" ]]; then
        record_check "PASS" "Architecture" "$arch"
    else
        record_check "WARN" "Architecture" "$arch (x86_64 recommended)"
    fi

    # Package manager
    if command_exists pacman; then
        record_check "PASS" "Package Manager" "pacman (Arch)"
    else
        record_check "FAIL" "Package Manager" "pacman not found — this script is for Arch/Omarchy"
    fi

    # Resources
    local total_ram_kb free_disk_kb
    total_ram_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
    local ram_gb=$(( total_ram_kb / 1024 / 1024 ))
    if (( ram_gb >= MIN_RAM_GB )); then
        record_check "PASS" "Memory" "${ram_gb} GiB"
    else
        record_check "WARN" "Memory" "${ram_gb} GiB (recommended ≥${MIN_RAM_GB})"
    fi

    free_disk_kb=$(df -k / | awk 'NR==2 {print $4}')
    local disk_gb=$(( free_disk_kb / 1024 / 1024 ))
    if (( disk_gb >= MIN_DISK_GB )); then
        record_check "PASS" "Free Disk (/)" "${disk_gb} GiB"
    else
        record_check "FAIL" "Free Disk (/)" "${disk_gb} GiB (need ≥${MIN_DISK_GB})"
    fi

    # Required tools
    command_exists curl && record_check "PASS" "curl" "present" || record_check "FAIL" "curl" "required"

    # Network
    if curl -fsSL --max-time 8 https://get.docker.com -o /dev/null 2>/dev/null; then
        record_check "PASS" "Docker resources" "reachable"
    else
        record_check "FAIL" "Docker resources" "unreachable"
    fi
    if curl -fsSL --max-time 8 https://ollama.com/install.sh -o /dev/null 2>/dev/null; then
        record_check "PASS" "Ollama install script" "reachable"
    else
        record_check "FAIL" "Ollama install script" "unreachable"
    fi

    # Docker status
    if command_exists docker; then
        local dpath; dpath=$(which docker)
        if [[ "$dpath" == /snap/* ]]; then
            record_check "WARN" "Docker" "Snap version detected (unusual on Omarchy)"
        else
            record_check "PASS" "Docker" "$(docker --version 2>/dev/null || echo 'present')"
        fi
    else
        record_check "PASS" "Docker" "not installed yet"
    fi

    # Ollama status
    if command_exists ollama; then
        record_check "PASS" "Ollama" "$(ollama --version 2>/dev/null || 'present')"
    else
        record_check "PASS" "Ollama" "not installed yet"
    fi

    # Port 11434
    if ss -tlnp 2>/dev/null | grep -q ":11434"; then
        record_check "WARN" "Port 11434" "in use (may conflict)"
    else
        record_check "PASS" "Port 11434" "available"
    fi

    # Snap (uncommon but check)
    if command_exists snap && (snap list docker &>/dev/null || snap list ollama &>/dev/null); then
        record_check "WARN" "Snap packages" "Docker or Ollama found via Snap (unusual on Omarchy)"
    else
        record_check "PASS" "Snap packages" "No conflicting Snaps detected"
    fi

    # Sudo
    if sudo -n true 2>/dev/null; then
        record_check "PASS" "Sudo" "passwordless available"
    else
        record_check "WARN" "Sudo" "will require password"
    fi

    # GPU (info)
    if command_exists nvidia-smi && nvidia-smi -L &>/dev/null; then
        record_check "PASS" "NVIDIA GPU" "$(nvidia-smi -L | head -1)"
    else
        record_check "PASS" "GPU" "No NVIDIA GPU detected (CPU mode)"
    fi

    echo ""
    echo -e "  Summary: ${GREEN}${CHECK_PASSED} passed${NC}, ${YELLOW}${CHECK_WARNED} warnings${NC}, ${RED}${CHECK_FAILED} failures${NC}"
}

print_check_summary() {
    if (( CHECK_FAILED > 0 )) && ! $FORCE; then
        error "Critical pre-flight failures detected."
        echo "Use --force to continue anyway."
        return 1
    fi
    return 0
}

show_planned_actions() {
    print_header "PLANNED ACTIONS (Omarchy / Arch)"

    echo "  • Install official Docker via pacman (if missing)"
    echo "  • Install official Ollama via official script"
    echo "  • Add user to docker + ollama groups"
    if ! $SKIP_MODEL; then
        echo "  • Pull model: $TARGET_MODEL"
    fi
    if $INSTALL_AIPERF; then
        echo "  • Create Python venv + install AIPerf"
    fi
    if $INSTALL_TOOLS; then
        echo "  • Install useful tools (btop, lazydocker, lazygit, nvtop if applicable)"
    fi
    echo ""
}

confirm_proceed() {
    if $NON_INTERACTIVE || $REPORT_ONLY; then return 0; fi
    read -r -p "Proceed with the above actions? [y/N] " ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted by user."
}

# =============================================================================
# DEPLOYMENT PHASES (Arch version)
# =============================================================================

install_docker_arch() {
    print_header "PHASE 1: Docker (Arch / Omarchy)"

    if command_exists docker && ! which docker | grep -q /snap/; then
        success "Docker already present: $(docker --version)"
        return
    fi

    log "Installing Docker via pacman..."
    sudo pacman -Sy --noconfirm docker

    sudo systemctl enable --now docker || true

    success "Docker installed and service started"
    NEED_RELOGIN=true
}

configure_groups() {
    print_header "PHASE 2: User Groups"

    if ! groups "$USER" | grep -qw docker; then
        log "Adding $USER to docker group..."
        sudo usermod -aG docker "$USER"
        NEED_RELOGIN=true
        success "Added to docker group"
    else
        success "Already in docker group"
    fi
}

add_ollama_group() {
    if ! getent group ollama &>/dev/null; then
        warn "ollama group not found yet (Ollama may not have created it)"
        return
    fi

    if ! groups "$USER" | grep -qw ollama; then
        log "Adding $USER to ollama group..."
        sudo usermod -aG ollama "$USER"
        NEED_RELOGIN=true
        success "Added to ollama group"
    else
        success "Already in ollama group"
    fi
}

install_ollama() {
    print_header "PHASE 3: Official Ollama"

    if [[ -x /usr/local/bin/ollama ]]; then
        success "Ollama already installed"
    else
        log "Installing Ollama using official script..."
        curl -fsSL https://ollama.com/install.sh | sh
        success "Ollama installed"
    fi

    if ! systemctl is-active --quiet ollama 2>/dev/null; then
        sudo systemctl enable --now ollama
    fi
    success "Ollama service: $(systemctl is-active ollama 2>/dev/null || echo 'unknown')"

    add_ollama_group
}

pull_model() {
    if $SKIP_MODEL; then
        log "Skipping model pull"
        return
    fi

    print_header "PHASE 4: Pulling Model"

    log "Pulling $TARGET_MODEL ..."

    if groups "$USER" | grep -qw ollama; then
        ollama pull "$TARGET_MODEL"
    else
        warn "ollama group not active in this shell. Using sudo..."
        sudo ollama pull "$TARGET_MODEL"
    fi
    success "Model $TARGET_MODEL ready"
}

setup_aiperf() {
    if ! $INSTALL_AIPERF; then return; fi

    print_header "PHASE 5: AIPerf"

    if [[ ! -d "$VENV_DIR" ]]; then
        python3 -m venv "$VENV_DIR"
    fi

    # shellcheck disable=SC1091
    source "$VENV_DIR/bin/activate"
    # Use python -m pip for robustness inside venv; --no-cache-dir avoids
    # "Cache entry deserialization failed" warnings (common with mixed
    # Python/pip cache states or newer pip versions).
    python -m pip install --upgrade pip --quiet --no-cache-dir
    python -m pip install "aiperf${AIPERF_EXTRAS:+[$AIPERF_EXTRAS]}" --quiet --no-cache-dir
    success "AIPerf installed: $(aiperf --version)"
    deactivate || true
}

install_useful_tools() {
    if ! $INSTALL_TOOLS; then return; fi

    print_header "PHASE 6: Useful Monitoring Tools (Omarchy-friendly)"

    local tools_to_install=()

    # btop - excellent modern resource monitor (very popular in Omarchy)
    if ! pacman -Qi btop &>/dev/null; then
        tools_to_install+=("btop")
    fi

    # lazydocker - beautiful Docker TUI (highly recommended for this workload)
    if ! pacman -Qi lazydocker &>/dev/null; then
        # lazydocker is in the AUR. Try yay or paru first.
        if command_exists yay; then
            log "Installing lazydocker via yay (AUR)..."
            yay -S --noconfirm lazydocker || warn "Failed to install lazydocker via yay"
        elif command_exists paru; then
            log "Installing lazydocker via paru (AUR)..."
            paru -S --noconfirm lazydocker || warn "Failed to install lazydocker via paru"
        else
            warn "lazydocker is in the AUR. Please install it manually with your AUR helper (yay/paru)."
            warn "Example: yay -S lazydocker"
        fi
    fi

    # lazygit - very useful for git workflows (often already in Omarchy)
    if ! pacman -Qi lazygit &>/dev/null; then
        tools_to_install+=("lazygit")
    fi

    # nvtop - NVIDIA GPU monitoring (only if NVIDIA card detected)
    if command_exists nvidia-smi && nvidia-smi -L &>/dev/null; then
        if ! pacman -Qi nvtop &>/dev/null; then
            tools_to_install+=("nvtop")
        fi
    fi

    if (( ${#tools_to_install[@]} > 0 )); then
        log "Installing additional tools via pacman: ${tools_to_install[*]}"
        sudo pacman -Sy --noconfirm "${tools_to_install[@]}" || warn "Some tools failed to install"
    else
        success "All requested monitoring tools are already installed"
    fi

    success "Useful tools installation phase complete"
}

# =============================================================================
# FINAL REPORT
# =============================================================================

generate_report() {
    local duration=$(( $(date +%s) - START_TIME ))
    local report_file="$HOME/aiperf-omarchy-deployment-report-$(date +%Y%m%d-%H%M%S).txt"

    print_header "DEPLOYMENT REPORT (Omarchy)"

    {
        echo "Omarchy Linux - Ollama + AIPerf Deployment Report"
        echo "Generated: $(date)"
        echo "Hostname: $(hostname)"
        echo "Duration: ${duration}s"
        echo ""
        echo "=== SYSTEM ==="
        cat /etc/os-release 2>/dev/null || true
        uname -a
        echo ""

        if command_exists omarchy; then
            echo "=== OMARCHY ==="
            echo "omarchy command available: Yes"
            omarchy --version 2>/dev/null || true
            echo ""
        fi

        echo "=== COMPONENTS ==="
        echo "Docker : $(docker --version 2>/dev/null || echo 'N/A')"
        echo "Ollama : $(/usr/local/bin/ollama --version 2>/dev/null || echo 'N/A')"
        if $INSTALL_AIPERF && [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf : $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'installed')"
        fi
        echo ""
        echo "=== MODEL ==="
        ollama list 2>/dev/null || true
        echo ""
        echo "=== CONNECTIVITY ==="
        curl -s http://localhost:11434/api/version || echo "API not responding"
        echo ""
        echo "=== GROUPS ==="
        groups "$USER"
        echo ""
        echo "=== OMARCHY RECOMMENDATIONS ==="
        if command_exists omarchy; then
            echo "• After making system changes, update Omarchy:"
            echo "    omarchy update"
            echo "  or via menu: Super + Alt + Space → Update"
        else
            echo "• Run 'sudo pacman -Syu' regularly to stay up to date."
        fi
        echo ""
        echo "=== NEXT STEPS ==="
        if $NEED_RELOGIN; then
            echo "• Log out and back in (or run 'newgrp docker && newgrp ollama')"
            echo "  for group changes to take full effect."
        fi
        echo ""
        echo "Example AIPerf command:"
        echo "  # For Qwen models (e.g. qwen3.6:35b) use the exact HF tokenizer ID:"
        echo "  #   TOKENIZER=Qwen/Qwen3.6-35B-A3B"
        echo "  # If tokenizer load fails (misspelled name, private repo, etc.):"
        echo "  #   append --use-server-token-count (uses server token counts, no synthetic prompts)"
        echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
        echo "      --tokenizer $TOKENIZER --url http://localhost:11434 --request-count 10"
        echo ""
    } | tee "$report_file"

    success "Report saved: $report_file"
}

# =============================================================================
# MAIN
# =============================================================================

main() {
    print_header "Ollama + AIPerf Deployment for Omarchy Linux (Arch)"

    log "Target model: $TARGET_MODEL"
    log "Mode: $(if $REPORT_ONLY; then echo "REPORT ONLY"; else echo "DEPLOY"; fi)"

    run_preflight_checks

    if ! print_check_summary; then
        if $REPORT_ONLY; then
            success "Pre-flight complete. No changes made."
            return 0
        fi
        $FORCE || exit 1
    fi

    if $REPORT_ONLY; then
        success "Pre-flight complete. No changes made."
        return 0
    fi

    show_planned_actions
    confirm_proceed

    install_docker_arch
    configure_groups
    install_ollama
    pull_model
    if $INSTALL_LMCACHE; then
        install_lmcache_linux   # reuse/adapt; may need arch-specific CUDA/ROCm pkgs
    fi
    setup_aiperf
    install_useful_tools

    generate_report

    success "Deployment finished in $(( $(date +%s) - START_TIME ))s"
    if $NEED_RELOGIN; then
        warn "Log out and back in to activate new group memberships."
    fi
}

install_lmcache_linux() {
    print_header "LMCache (omarchy/arch - see ubuntu script for full)"
    local venv="${VENV_DIR:-$HOME/.venv-lmcache}"
    [[ -d "$venv" ]] || python3 -m venv "$venv"
    source "$venv/bin/activate" 2>/dev/null || true
    pip install --upgrade pip lmcache || warn "pip lmcache may need CUDA setup or source build on Arch"
    deactivate 2>/dev/null || true
    success "LMCache attempted in $venv. For vLLM integration follow https://docs.lmcache.ai"
}

main "$@"
