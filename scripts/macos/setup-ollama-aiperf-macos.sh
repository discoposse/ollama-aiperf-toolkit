#!/bin/bash
#
# setup-ollama-aiperf-macos.sh
#
# Full deployment script for a clean, production-style Ollama + Docker + AIPerf environment
# on macOS (Apple Silicon arm64 recommended; Intel x86_64 supported).
#
# Key macOS-specific notes (why this is separate from Ubuntu/Omarchy scripts):
#   - Uses official Ollama install.sh (installs Ollama.app to /Applications + CLI symlink)
#   - Docker installed via Homebrew cask (Docker Desktop) — the standard on macOS
#   - No Snap, no pacman/apt, no systemd, no 'usermod' groups
#   - Permissions for docker/ollama are managed by Docker Desktop and Ollama.app
#   - OS detection via sw_vers instead of /etc/os-release
#   - Memory via sysctl, port checks via lsof
#   - Extra tools (btop, lazydocker, lazygit) installed via Homebrew
#   - Apple Silicon (arm64) is preferred for LLM workloads due to unified memory
#
# Features:
#   - Extensive pre-flight checks with PASS/WARN/FAIL
#   - Official methods only
#   - Optional AIPerf Python venv
#   - Optional useful tooling via brew
#   - Detailed deployment report
#
# Usage examples:
#   ./setup-ollama-aiperf-macos.sh
#   ./setup-ollama-aiperf-macos.sh --yes --with-aiperf --install-tools
#   ./setup-ollama-aiperf-macos.sh --report-only
#   TARGET_MODEL="llama3.2:3b" ./setup-ollama-aiperf-macos.sh --yes
#
# Prerequisites (recommended):
#   - macOS 14 Sonoma or later (Ollama requirement)
#   - Homebrew (script can help install it)
#
# After setup:
#   - Open Docker Desktop app if prompted (first run requires accepting license)
#   - Ollama app will start automatically (menu bar icon)
#   - Run validate script after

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

# vLLM support (especially for macOS via vllm-metal for more server tuning options with aiperf)
VLLM_VENV="${VLLM_VENV:-$HOME/.venv-vllm-metal}"
INSTALL_VLLM=false
VLLM_MODEL="${VLLM_MODEL:-${TOKENIZER:-ibm-granite/granite-4.0-micro}}"  # HF repo id for vLLM (defaults to matching the tokenizer; override for other models)

# LMCache (KV cache offloading/sharing for vLLM; full support Linux CUDA, CLI-only on macOS)
LMCACHE_VENV="${LMCACHE_VENV:-$HOME/.venv-lmcache}"
INSTALL_LMCACHE=false
LMCACHE_MODE="${LMCACHE_MODE:-cli}"  # cli (any OS) or full (Linux CUDA recommended)

# Minimum requirements
MIN_DISK_GB=20
MIN_RAM_GB=8
MIN_MACOS_VERSION="14.0"   # Sonoma+

# =============================================================================
# INTERNAL STATE
# =============================================================================
SCRIPT_NAME=$(basename "$0")
NON_INTERACTIVE=false
SKIP_MODEL=false
INSTALL_AIPERF=false
REPORT_ONLY=false
FORCE=false
INSTALL_TOOLS=false
INSTALL_VLLM=false
INSTALL_LMCACHE=false

CHECK_PASSED=0
CHECK_WARNED=0
CHECK_FAILED=0
declare -a CHECK_RESULTS=()

NEED_RESTART_DOCKER=false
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

# Portable version compare (e.g. "14.5" >= "14.0")
version_ge() {
    # Returns 0 if $1 >= $2
    [ "$(printf '%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

# =============================================================================
# PYTHON HELPERS (AIPerf requires 3.10 <= Python < 3.14)
# =============================================================================

# Returns major.minor for a python interpreter, e.g. "3.12"
get_python_version() {
    local py="$1"
    "$py" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "0.0"
}

# Returns 0 (true) if the python version string is compatible with AIPerf
is_python_compatible() {
    local ver="$1"
    [[ "$ver" =~ ^3\.(1[0-3])$ ]]
}

# Finds a compatible Python (3.10-3.13). Prints the executable path/name to stdout.
# Tries explicit 3.x first, falls back to python3. If none compatible and brew is
# available, installs python@3.12 and returns its python3.12 binary.
find_or_install_compatible_python() {
    local candidates=(python3.13 python3.12 python3.11 python3.10 python3)

    for cand in "${candidates[@]}"; do
        if command_exists "$cand"; then
            local ver
            ver=$(get_python_version "$cand")
            if is_python_compatible "$ver"; then
                echo "$cand"
                return 0
            fi
        fi
    done

    # No compatible version found — try to install one via Homebrew
    if command_exists brew; then
        log "No compatible Python (3.10–3.13) found. Installing python@3.12 via Homebrew for AIPerf..."
        if brew install python@3.12 --quiet >/dev/null 2>&1; then
            local prefix
            prefix=$(brew --prefix python@3.12 2>/dev/null || true)
            if [[ -n "$prefix" && -x "$prefix/bin/python3.12" ]]; then
                echo "$prefix/bin/python3.12"
                return 0
            fi
            if command_exists python3.12; then
                echo "python3.12"
                return 0
            fi
        else
            warn "brew install python@3.12 failed or was interrupted."
        fi
    fi

    # Give up and return whatever python3 is there (will warn later)
    if command_exists python3; then
        echo "python3"
    fi
    return 1
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        -y|--yes|--assume-yes) NON_INTERACTIVE=true; shift ;;
        --skip-model)          SKIP_MODEL=true; shift ;;
        --with-aiperf)         INSTALL_AIPERF=true; shift ;;
        --install-tools)       INSTALL_TOOLS=true; shift ;;
        --with-vllm)           INSTALL_VLLM=true; shift ;;
        --with-lmcache)        INSTALL_LMCACHE=true; shift ;;
        --report-only)         REPORT_ONLY=true; shift ;;
        --force)               FORCE=true; shift ;;
        -h|--help)
            cat <<EOF
Usage: $SCRIPT_NAME [options]

macOS-specific deployment for Ollama + Docker Desktop + AIPerf.

Options:
  -y, --yes            Non-interactive mode (auto-confirm)
  --skip-model         Do not pull the target model
  --with-aiperf        Create venv and install AIPerf (requires Python 3.10–3.13; script will install python@3.12 via brew if needed)
  --install-tools      Install useful tools via Homebrew (btop, lazydocker, lazygit)
  --with-vllm          Install vLLM (on macOS: vllm-metal for Apple Silicon via official installer; enables more tuning than Ollama when using aiperf)
  --with-lmcache       Install LMCache (macOS: lmcache-cli for remote server/CLI; Linux: full for vLLM KV cache offloading per https://docs.lmcache.ai)
  --report-only        Run pre-flight checks and print report only (no changes)
  --force              Proceed even if some pre-checks fail
  -h, --help           Show this help

Environment variables:
  TARGET_MODEL=...     Override model to pull (default: granite4:350m)
  VENV_DIR=...         Override venv path for AIPerf

Examples:
  ./setup-ollama-aiperf-macos.sh --yes --with-aiperf --install-tools
  ./setup-ollama-aiperf-macos.sh --yes --with-vllm
  ./setup-ollama-aiperf-macos.sh --yes --with-vllm --with-lmcache
  TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./setup-ollama-aiperf-macos.sh --yes
  # For vLLM, prefer HF model ids:
  VLLM_MODEL="Qwen/Qwen2.5-7B-Instruct" ./setup-ollama-aiperf-macos.sh --yes --with-vllm
  # LMCache (for KV cache with vLLM):
  ./setup-ollama-aiperf-macos.sh --yes --with-vllm --with-lmcache
EOF
            exit 0
            ;;
        *) die "Unknown option: $1" ;;
    esac
done

# =============================================================================
# PRE-FLIGHT CHECKS (macOS tuned)
# =============================================================================

run_preflight_checks() {
    print_header "PRE-FLIGHT CHECKS (macOS)"

    CHECK_PASSED=0
    CHECK_WARNED=0
    CHECK_FAILED=0
    CHECK_RESULTS=()

    # --- macOS Detection (hard requirement) ---
    local os_name os_version
    if [[ "$(uname -s)" != "Darwin" ]]; then
        record_check "FAIL" "Operating System" "This script is for macOS (Darwin) only. Use Ubuntu/Omarchy scripts on Linux."
        return
    fi

    os_name=$(sw_vers -productName 2>/dev/null || echo "macOS")
    os_version=$(sw_vers -productVersion 2>/dev/null || echo "unknown")
    record_check "PASS" "Operating System" "$os_name $os_version"

    # macOS version check
    if [[ "$os_version" != "unknown" ]]; then
        local major_minor
        major_minor=$(echo "$os_version" | cut -d. -f1,2)
        if version_ge "$major_minor" "$MIN_MACOS_VERSION"; then
            record_check "PASS" "macOS Version" "$os_version (supported, ≥$MIN_MACOS_VERSION)"
        else
            record_check "WARN" "macOS Version" "$os_version (Ollama officially requires macOS 14 Sonoma+)"
        fi
    fi

    # Kernel / arch
    local kernel arch
    kernel=$(uname -r)
    record_check "PASS" "Kernel" "$kernel"

    arch=$(uname -m)
    if [[ "$arch" == "arm64" ]]; then
        record_check "PASS" "Architecture" "$arch (Apple Silicon — recommended for LLMs)"
    elif [[ "$arch" == "x86_64" ]]; then
        record_check "PASS" "Architecture" "$arch (Intel)"
    else
        record_check "WARN" "Architecture" "$arch (untested)"
    fi

    # --- Resources ---
    local total_mem_bytes total_ram_gb free_disk_kb free_disk_gb
    total_mem_bytes=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
    total_ram_gb=$(( total_mem_bytes / 1024 / 1024 / 1024 ))
    if (( total_ram_gb >= MIN_RAM_GB )); then
        record_check "PASS" "Memory" "${total_ram_gb} GiB"
    else
        record_check "WARN" "Memory" "${total_ram_gb} GiB (recommended: ≥${MIN_RAM_GB} GiB)"
    fi

    free_disk_kb=$(df -k / | awk 'NR==2 {print $4}')
    free_disk_gb=$(( free_disk_kb / 1024 / 1024 ))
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

    if command_exists brew; then
        record_check "PASS" "Homebrew" "$(brew --version | head -1)"
    else
        record_check "WARN" "Homebrew" "Not installed (recommended for --install-tools or if script needs to manage Docker Desktop)"
    fi

    if command_exists python3; then
        local pyver py_full
        pyver=$(get_python_version python3)
        py_full=$(python3 --version 2>/dev/null | head -1)
        if is_python_compatible "$pyver"; then
            record_check "PASS" "python3" "$py_full (AIPerf compatible)"
        else
            record_check "WARN" "python3" "$py_full (AIPerf requires Python >=3.10 and <3.14; 3.14+ commonly causes cyclopts/ForwardRef crashes at runtime)"
        fi
    else
        record_check "WARN" "python3" "Not found (required for AIPerf; brew can provide a compatible version)"
    fi

    # --- Network reachability (same endpoints as Linux) ---
    if curl -fsSL --max-time 8 https://get.docker.com -o /dev/null 2>/dev/null; then
        record_check "PASS" "Docker resources" "reachable"
    else
        record_check "FAIL" "Docker resources" "unreachable"
    fi

    if curl -fsSL --max-time 8 https://ollama.com/install.sh -o /dev/null 2>/dev/null; then
        record_check "PASS" "Ollama install server" "reachable"
    else
        record_check "FAIL" "Ollama install server" "unreachable"
    fi

    if $INSTALL_VLLM; then
        if curl -fsSL --max-time 8 https://raw.githubusercontent.com/vllm-project/vllm-metal/main/install.sh -o /dev/null 2>/dev/null; then
            record_check "PASS" "vLLM Metal install server" "reachable"
        else
            record_check "FAIL" "vLLM Metal install server" "unreachable (needed for --with-vllm)"
        fi
    fi

    # --- Conflicting / existing installs ---
    if command_exists docker; then
        local dver
        dver=$(docker --version 2>/dev/null | head -1 || echo "present")
        # On mac, docker is almost always Docker Desktop
        record_check "PASS" "Docker CLI" "$dver"
    else
        record_check "PASS" "Docker CLI" "not installed yet"
    fi

    if command_exists ollama; then
        local over
        # ollama --version may only emit warnings (when server not up); extract version number if present
        over=$(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
        if [[ -n "${over:-}" ]]; then
            record_check "PASS" "Ollama CLI" "v$over"
        else
            record_check "PASS" "Ollama CLI" "present"
        fi
    else
        record_check "PASS" "Ollama CLI" "not installed yet"
    fi

    # Check if Ollama.app exists (installed via DMG or previous run)
    if [[ -d "/Applications/Ollama.app" ]]; then
        record_check "PASS" "Ollama.app" "present in /Applications"
    else
        record_check "PASS" "Ollama.app" "not installed yet"
    fi

    # --- Port 11434 ---
    if command_exists lsof && lsof -iTCP:11434 -sTCP:LISTEN -t >/dev/null 2>&1; then
        record_check "WARN" "Port 11434" "already in use (may conflict with Ollama)"
    elif netstat -an 2>/dev/null | grep -q "11434.*LISTEN"; then
        record_check "WARN" "Port 11434" "already in use (may conflict)"
    else
        record_check "PASS" "Port 11434" "available"
    fi

    # --- Docker Desktop status (if docker present) ---
    if command_exists docker; then
        if docker info >/dev/null 2>&1; then
            record_check "PASS" "Docker daemon" "responsive (Docker Desktop running)"
        else
            if [[ -d "/Applications/Docker.app" ]]; then
                record_check "WARN" "Docker daemon" "Docker Desktop installed (/Applications/Docker.app) but daemon not responding yet (open/ensure Docker Desktop is running)"
            else
                record_check "WARN" "Docker daemon" "CLI present but daemon not responding (start Docker Desktop)"
            fi
        fi
    fi

    # Dedicated check for full Docker Desktop app (DMG/cask/official installs)
    if [[ -d "/Applications/Docker.app" ]]; then
        record_check "PASS" "Docker Desktop app" "present at /Applications/Docker.app (full installation detected)"
    fi

    # --- Ollama process / app status ---
    if pgrep -x Ollama >/dev/null 2>&1 || pgrep -f "Ollama.app" >/dev/null 2>&1; then
        record_check "PASS" "Ollama runtime" "Ollama.app appears to be running"
    else
        record_check "PASS" "Ollama runtime" "not currently running (will be started on install)"
    fi

    # --- Sudo access (may be needed for brew cask or symlink) ---
    if sudo -n true 2>/dev/null; then
        record_check "PASS" "Passwordless sudo" "available"
    else
        record_check "WARN" "Passwordless sudo" "may prompt for password (common on macOS)"
    fi

    # --- GPU / Silicon info ---
    if [[ "$arch" == "arm64" ]]; then
        record_check "PASS" "Apple Silicon GPU" "Unified memory architecture (excellent for LLMs)"
        if $INSTALL_VLLM; then
            record_check "PASS" "vLLM Metal" "Will install (requires arm64 + Python 3.12 native)"
        fi
    else
        record_check "PASS" "GPU" "Intel Mac (no dedicated GPU acceleration for Ollama)"
        if $INSTALL_VLLM; then
            record_check "WARN" "vLLM Metal" "Requested but vLLM Metal requires Apple Silicon arm64; will skip at install time"
        fi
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
    print_header "PLANNED ACTIONS (macOS)"

    local has_brew has_docker_app has_working_docker needs_brew_for_docker
    has_brew=$(command_exists brew && echo true || echo false)
    has_docker_app=$([[ -d /Applications/Docker.app ]] && echo true || echo false)
    if command_exists docker && docker info >/dev/null 2>&1; then
        has_working_docker=true
    else
        has_working_docker=false
    fi
    needs_brew_for_docker=$(! $has_docker_app && ! $has_working_docker && echo true || echo false)

    if ! $has_brew && ( $needs_brew_for_docker || $INSTALL_TOOLS || $INSTALL_AIPERF ); then
        echo "  • Ensure Homebrew is installed (required for Docker/tools/AIPerf on this run)"
    fi

    if $has_docker_app || $has_working_docker; then
        echo "  • Docker Desktop: full installation already present (will ensure running if needed)"
    else
        echo "  • Install/ensure Docker Desktop (official DMG or via Homebrew cask if brew available)"
    fi

    echo "  • Install/ensure official Ollama (via ollama.com/install.sh → Ollama.app)"
    echo "  • Start Ollama.app (hidden) if not running"

    if ! $has_working_docker && ( $has_docker_app || ! $has_brew ); then
        echo "  • Ensure Docker Desktop daemon is responsive (may require launching the app)"
    fi

    if ! $SKIP_MODEL; then
        echo "  • Pull model: $TARGET_MODEL"
    fi
    if $INSTALL_AIPERF; then
        echo "  • Create Python venv at $VENV_DIR and install AIPerf"
    fi
    if $INSTALL_VLLM; then
        echo "  • Install vLLM Metal (Apple Silicon) to $VLLM_VENV (for advanced aiperf tuning vs Ollama)"
    fi
    if $INSTALL_LMCACHE; then
        echo "  • Install LMCache (macOS: lmcache-cli to $LMCACHE_VENV or system; full GPU version on Linux)"
    fi
    if $INSTALL_TOOLS; then
        echo "  • Install useful tools via Homebrew (btop, lazydocker, lazygit)"
    fi
    echo ""
    echo "  Note: If this is the very first launch of Docker Desktop, you must accept the license in the GUI."
    echo ""
}

confirm_proceed() {
    if $NON_INTERACTIVE || $REPORT_ONLY; then
        return 0
    fi
    read -r -p "Proceed with the above actions? [y/N] " response
    [[ "$response" =~ ^[Yy]$ ]] || die "Aborted by user."
}

# =============================================================================
# MAIN DEPLOYMENT PHASES (macOS)
# =============================================================================

ensure_homebrew() {
    if command_exists brew; then
        success "Homebrew already installed: $(brew --version | head -1)"
        return
    fi

    print_header "PHASE 0: Installing Homebrew"

    if $NON_INTERACTIVE; then
        warn "Installing Homebrew in non-interactive mode. This may require interaction."
    fi

    log "Installing Homebrew (official installer)..."
    # NONINTERACTIVE=1 helps for CI but still may prompt; we proceed anyway
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || {
        warn "Homebrew install script completed with warnings or user input required."
    }

    # Add brew to PATH for this shell (common on Apple Silicon and Intel)
    if [[ -x "/opt/homebrew/bin/brew" ]]; then
        eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x "/usr/local/bin/brew" ]]; then
        eval "$(/usr/local/bin/brew shellenv)"
    fi

    if command_exists brew; then
        success "Homebrew installed and available in this shell"
        brew update -q || true
    else
        warn "Homebrew not detected in PATH after install. You may need to restart your terminal."
        warn "Typical next step: eval \"\$($(brew --prefix)/bin/brew shellenv)\""
    fi
}

install_docker_desktop() {
    print_header "PHASE 1: Docker Desktop (macOS)"

    local has_app has_cli has_working
    has_app=$([[ -d "/Applications/Docker.app" ]] && echo true || echo false)
    has_cli=$(command_exists docker && echo true || echo false)
    has_working=false
    if $has_cli && docker info >/dev/null 2>&1; then
        has_working=true
    fi

    if $has_working; then
        success "Docker already working: $(docker --version 2>/dev/null | head -1)"
        return
    fi

    if $has_app && $has_cli; then
        # Full Docker Desktop (official DMG, cask, or other) is already installed
        log "Full Docker Desktop installation detected (/Applications/Docker.app + CLI present)."
        log "Ensuring Docker Desktop is launched so the daemon can start..."
        open -a Docker 2>/dev/null || true
        NEED_RESTART_DOCKER=true
        success "Docker Desktop app present (full installation respected — not re-installed by this script)."
        info "If 'docker' commands are not yet responsive, open Docker Desktop from Applications and wait for the engine to fully initialize."
        return
    fi

    # At this point we may need to install it
    if ! command_exists brew; then
        warn "Homebrew not available and no full Docker Desktop found."
        info "Please install Docker Desktop manually (recommended official way):"
        info "  https://www.docker.com/products/docker-desktop/ (drag DMG to Applications)"
        info "After installing + first launch (accept license), re-run this script or the validate script."
        NEED_RESTART_DOCKER=true
        return
    fi

    if brew list --cask docker-desktop &>/dev/null || $has_cli; then
        success "Docker Desktop cask or CLI already present"
    else
        log "Installing Docker Desktop via Homebrew cask (this can take a while)..."
        brew install --cask docker-desktop --quiet || {
            warn "brew install --cask docker-desktop encountered an issue (may still be usable)"
        }
    fi

    # Try to launch it
    if [[ -d "/Applications/Docker.app" ]]; then
        log "Opening Docker Desktop app..."
        open -a Docker 2>/dev/null || true
        NEED_RESTART_DOCKER=true
        success "Docker Desktop launched (or was already open). First run requires accepting the license in the GUI."
    else
        warn "Docker.app not found in /Applications after cask install. You may need to open it manually."
        NEED_RESTART_DOCKER=true
    fi

    info "If docker commands fail, open Docker Desktop from Applications, wait for the whale icon / engine to start, then continue."
}

install_ollama_macos() {
    print_header "PHASE 2: Official Ollama (macOS)"

    local has_official_cli has_official_app
    has_official_cli=$([[ -x /usr/local/bin/ollama ]] && echo true || echo false)
    has_official_app=$([[ -d /Applications/Ollama.app ]] && echo true || echo false)

    if $has_official_app && $has_official_cli; then
        success "Official Ollama already fully installed (Ollama.app + /usr/local/bin/ollama)"
        /usr/local/bin/ollama --version 2>/dev/null || true
    elif $has_official_app; then
        success "Ollama.app already present (official installation detected)"
        # CLI symlink may be missing or pointing elsewhere; installer can fix, but we proceed to ensure
    else
        log "Installing Ollama using official install script (macOS path)..."
        curl -fsSL https://ollama.com/install.sh | sh
        success "Ollama installed"
    fi

    # Ensure app is running (install script usually starts it)
    if pgrep -x Ollama >/dev/null 2>&1 || pgrep -f "Ollama.app" >/dev/null 2>&1; then
        success "Ollama.app is running"
    else
        log "Starting Ollama.app (hidden)..."
        open -a Ollama --args hidden 2>/dev/null || true
        sleep 2
    fi

    # Best-effort wait for the Ollama API to become responsive (first start after install can take a few seconds)
    log "Waiting for Ollama API (http://localhost:11434) to respond..."
    for i in {1..12}; do
        if curl -fsS --max-time 2 http://localhost:11434/api/version >/dev/null 2>&1; then
            success "Ollama API is responding"
            break
        fi
        sleep 1
    done

    # Verify CLI works (may be brew one or the official symlink)
    if command_exists ollama; then
        success "Ollama CLI ready: $(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^/v/' || echo 'installed')"
    else
        warn "ollama command not yet in PATH. You may need to restart your terminal or run:"
        echo "  export PATH=\"/usr/local/bin:\$PATH\""
    fi
}

pull_model() {
    if $SKIP_MODEL; then
        log "Skipping model pull (--skip-model)"
        return
    fi

    print_header "PHASE 3: Pulling Model"

    log "Pulling $TARGET_MODEL (this may take several minutes depending on model size and connection)..."

    # On macOS no special groups; just run
    if command_exists ollama; then
        ollama pull "$TARGET_MODEL"
    else
        /usr/local/bin/ollama pull "$TARGET_MODEL"
    fi

    success "Model ready"
}

install_vllm_metal() {
    print_header "PHASE 2.5: vLLM Metal for Apple Silicon (macOS)"

    if [[ "$(uname -m)" != "arm64" ]]; then
        warn "vLLM Metal requires Apple Silicon (arm64). Current arch: $(uname -m). Skipping."
        return
    fi

    if [[ -x "$VLLM_VENV/bin/vllm" ]]; then
        success "vLLM Metal already installed ($VLLM_VENV/bin/vllm present)"
        return
    fi

    log "Installing vLLM Metal via official installer (https://github.com/vllm-project/vllm-metal)..."
    log "This provides a high-performance vLLM backend using MLX on Apple Silicon."
    log "Requires native arm64 Python 3.12 (installer will help set up venv at $VLLM_VENV)."

    # Ensure a suitable python is around; installer prefers 3.12 arm64
    if command_exists brew && ! command_exists python3.12; then
        log "Installing python@3.12 via Homebrew (required for vLLM Metal)..."
        brew install python@3.12 --quiet || warn "python@3.12 install via brew had issues; vllm-metal installer may still succeed or guide you."
    fi

    curl -fsSL https://raw.githubusercontent.com/vllm-project/vllm-metal/main/install.sh | bash

    if [[ -x "$VLLM_VENV/bin/vllm" ]]; then
        success "vLLM Metal installed successfully."
        info "Activate with: source $VLLM_VENV/bin/activate"
        info "Start server e.g.: vllm serve \$VLLM_MODEL --port 8000   (or any supported HF model id)"
        info "Then use aiperf with --url http://localhost:8000/v1 (more tuning knobs than Ollama)"
    else
        warn "Installer finished but $VLLM_VENV/bin/vllm not found. Review any messages from the installer above."
        info "You can re-run the installer manually: curl -fsSL https://raw.githubusercontent.com/vllm-project/vllm-metal/main/install.sh | bash"
    fi
}

install_lmcache_macos() {
    print_header "PHASE 2.6: LMCache (macOS)"

    # On macOS (no CUDA), we install the lightweight CLI-only package which works on any OS for querying/benchmarking remote LMCache servers.
    # Full LMCache (with c_ops etc) requires Linux + NVIDIA GPU + CUDA per https://docs.lmcache.ai/getting_started/installation.html
    # We still allow installing 'lmcache' package if user wants (may have limited functionality).

    if [[ -x "$LMCACHE_VENV/bin/lmcache" || -x "$LMCACHE_VENV/bin/python" && -n "$( $LMCACHE_VENV/bin/python -c 'import lmcache; print(1)' 2>/dev/null || true )" ]]; then
        success "LMCache already present in $LMCACHE_VENV (or lmcache-cli)"
        return
    fi

    log "Installing LMCache CLI (lmcache-cli) for macOS / no-CUDA use. For full features use Linux + CUDA + vLLM integration."
    log "See compatibility: https://docs.lmcache.ai/getting_started/installation.html#compatibility-matrix"

    # Use the aiperf compatible python if possible, or system; create venv if not exist
    local PYTHON_BIN
    PYTHON_BIN=$(find_or_install_compatible_python 2>/dev/null || echo python3)

    if [[ ! -d "$LMCACHE_VENV" ]]; then
        log "Creating LMCache venv at $LMCACHE_VENV using $PYTHON_BIN"
        "$PYTHON_BIN" -m venv "$LMCACHE_VENV"
    fi

    # shellcheck disable=SC1091
    source "$LMCACHE_VENV/bin/activate" 2>/dev/null || true

    python -m pip install --upgrade pip --quiet --no-cache-dir
    python -m pip install lmcache-cli --quiet --no-cache-dir

    # Optionally install full lmcache too (for future or if user has other backends)
    if [[ "${INSTALL_LMCACHE_FULL:-false}" == "true" ]]; then
        python -m pip install lmcache --quiet --no-cache-dir || warn "Full lmcache install may have failed (expected without CUDA)"
    fi

    if command -v lmcache >/dev/null 2>&1 || python -c "import lmcache; print('lmcache imported')" 2>/dev/null; then
        success "LMCache CLI installed. 'lmcache' command available after activate $LMCACHE_VENV/bin/activate"
        info "For full LMCache + vLLM on Linux: pip install lmcache (in vLLM env), then use lmcache server + vllm --kv-transfer-config ..."
    else
        warn "LMCache install may not have completed cleanly."
    fi

    deactivate 2>/dev/null || true
}

setup_aiperf() {
    if ! $INSTALL_AIPERF; then
        return
    fi

    print_header "PHASE 4: AIPerf Environment"

    # Select a Python that AIPerf actually supports (3.10–3.13).
    # The default `python3` on this macOS is often 3.14+ (via `brew install python`),
    # which is explicitly unsupported by aiperf/cyclopts and causes the
    # "ForwardRef object has no attribute 'default_parameter'" crash at runtime.
    local PYTHON_BIN
    PYTHON_BIN=$(find_or_install_compatible_python) || true

    local pyver
    pyver=$(get_python_version "$PYTHON_BIN")
    if ! is_python_compatible "$pyver"; then
        warn "Selected Python $pyver is not officially supported by AIPerf (requires >=3.10 and <3.14)."
        warn "The install may succeed, but 'aiperf' will likely crash with cyclopts/ForwardRef errors."
        warn "Consider installing a compatible Python manually: brew install python@3.12"
    else
        log "Using compatible Python: $PYTHON_BIN ($pyver)"
    fi

    if [[ ! -d "$VENV_DIR" ]]; then
        log "Creating Python venv at $VENV_DIR using $PYTHON_BIN ..."
        "$PYTHON_BIN" -m venv "$VENV_DIR"
    fi

    # shellcheck disable=SC1091
    source "$VENV_DIR/bin/activate"

    log "Installing/Upgrading AIPerf..."
    # Use python -m pip for robustness inside venv; --no-cache-dir avoids
    # "Cache entry deserialization failed" warnings (common on macOS with
    # mixed Python/pip cache states, Homebrew Python, or newer pip versions).
    python -m pip install --upgrade pip --quiet --no-cache-dir
    if [[ -n "$AIPERF_EXTRAS" ]]; then
        python -m pip install "aiperf[$AIPERF_EXTRAS]" --quiet --no-cache-dir
    else
        python -m pip install aiperf --quiet --no-cache-dir
    fi

    success "AIPerf installed: $(aiperf --version 2>/dev/null || echo 'installed')"
    deactivate || true
}

install_useful_tools() {
    if ! $INSTALL_TOOLS; then
        return
    fi

    print_header "PHASE 5: Useful Monitoring Tools (via Homebrew)"

    if ! command_exists brew; then
        warn "Homebrew not available — skipping tool installation. Install brew and run 'brew install btop lazydocker lazygit' manually."
        return
    fi

    local tools_to_install=()

    for tool in btop lazygit; do
        if ! brew list "$tool" &>/dev/null; then
            tools_to_install+=("$tool")
        fi
    done

    # lazydocker is in core now
    if ! brew list lazydocker &>/dev/null; then
        tools_to_install+=("lazydocker")
    fi

    if (( ${#tools_to_install[@]} > 0 )); then
        log "Installing via brew: ${tools_to_install[*]}"
        brew install "${tools_to_install[@]}" --quiet || warn "Some brew installs may have failed or required confirmation"
    else
        success "Requested tools already installed via Homebrew"
    fi

    success "Tool installation phase complete"
}

# =============================================================================
# FINAL REPORT
# =============================================================================

generate_deployment_report() {
    local end_time duration
    end_time=$(date +%s)
    duration=$(( end_time - START_TIME ))

    local report_file="$HOME/aiperf-deployment-report-macos-$(date +%Y%m%d-%H%M%S).txt"

    print_header "DEPLOYMENT REPORT (macOS)"

    {
        echo "Ollama + Docker Desktop + AIPerf Deployment Report (macOS)"
        echo "Generated: $(date)"
        echo "Hostname: $(hostname)"
        echo "Duration: ${duration}s"
        echo ""
        echo "=== SYSTEM ==="
        sw_vers
        uname -a
        echo ""
        echo "=== INSTALLED COMPONENTS ==="
        echo "Docker:   $(docker --version 2>/dev/null | head -1 || echo 'not found / not running')"
        echo "Ollama:   $(ollama --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^/v/' || echo 'not found')"
        if $INSTALL_AIPERF && [[ -x "$VENV_DIR/bin/aiperf" ]]; then
            echo "AIPerf:   $("$VENV_DIR/bin/aiperf" --version 2>/dev/null || echo 'installed')"
        fi
        if $INSTALL_LMCACHE; then
            echo "LMCache:  (see venv $LMCACHE_VENV ; use 'lmcache' CLI after activate)"
        fi
        echo ""
        echo "=== OLLAMA STATUS ==="
        echo "Ollama.app present: $( [[ -d /Applications/Ollama.app ]] && echo 'yes' || echo 'no' )"
        echo "Ollama process:     $( pgrep -x Ollama >/dev/null 2>&1 && echo 'running' || echo 'not detected' )"
        echo ""
        echo "=== MODEL STATUS ==="
        ollama list 2>/dev/null || echo "ollama list failed (is the server running?)"
        echo ""
        if $INSTALL_VLLM; then
            echo "=== VLLM STATUS ==="
            echo "vLLM Metal venv: $VLLM_VENV"
            if [[ -x "$VLLM_VENV/bin/vllm" ]]; then
                echo "vLLM binary: present"
                source "$VLLM_VENV/bin/activate" 2>/dev/null || true
                "$VLLM_VENV/bin/vllm" --version 2>/dev/null || echo "vllm (version check after source)"
                deactivate 2>/dev/null || true
            else
                echo "vLLM binary: not found in venv (install may have had issues)"
            fi
            echo "To serve: source $VLLM_VENV/bin/activate && vllm serve ${VLLM_MODEL} --port 8000"
            echo ""
        fi
        if $INSTALL_LMCACHE; then
            echo "=== LMCACHE STATUS ==="
            echo "LMCache venv: $LMCACHE_VENV"
            if [[ -x "$LMCACHE_VENV/bin/lmcache" || -f "$LMCACHE_VENV/bin/python" ]]; then
                echo "LMCache CLI: present (activate to use 'lmcache' or python -m lmcache)"
                # try version
                (source "$LMCACHE_VENV/bin/activate" 2>/dev/null || true; python -c 'import lmcache; print("lmcache version:", getattr(lmcache, "__version__", "unknown"))' 2>/dev/null || echo "lmcache import ok")
            else
                echo "LMCache: install may have had issues"
            fi
            echo "For vLLM integration (Linux mainly): lmcache server + vllm --kv-transfer-config ..."
            echo ""
        fi
        echo "=== CONNECTIVITY ==="
        echo "Ollama API version:"
        curl -s --max-time 5 http://localhost:11434/api/version || echo "FAILED (is Ollama running?)"
        echo ""
        echo "=== USER / PERMISSIONS ==="
        echo "Current user: $USER"
        groups "$USER" 2>/dev/null || true
        echo ""
        echo "Note: On macOS, Docker Desktop and Ollama.app do not use the linux-style 'docker'/'ollama' groups."
        echo ""
        echo "=== RECOMMENDATIONS ==="
        if $NEED_RESTART_DOCKER; then
            echo "• Make sure Docker Desktop is running (open it from Applications if needed)."
            echo "  The first launch will ask you to accept the license agreement."
        fi
        echo "• Ollama menu bar app should be visible. Click it to manage models or quit."
        echo "• Example AIPerf command (after activating venv if used):"
        echo "  # For Qwen models (e.g. qwen3.6:35b) use the exact HF tokenizer ID:"
        echo "  #   TOKENIZER=Qwen/Qwen3.6-35B-A3B"
        echo "  # If tokenizer load fails (misspelled name, private repo, etc.):"
        echo "  #   append --use-server-token-count (uses server token counts, no synthetic prompts)"
        echo "  aiperf profile --model $TARGET_MODEL --streaming --endpoint-type chat \\"
        echo "      --tokenizer $TOKENIZER --url http://localhost:11434 --request-count 10"
        echo ""
        echo "• To start Ollama server manually if needed: ollama serve"
        if $INSTALL_VLLM; then
            echo ""
            echo "• vLLM (for more tuning options with aiperf than Ollama):"
            echo "  source $VLLM_VENV/bin/activate"
            echo "  vllm serve ${VLLM_MODEL} --port 8000"
            echo "  # then benchmark:"
            echo "  aiperf profile --model ${VLLM_MODEL} --streaming --endpoint-type chat \\"
            echo "      --tokenizer $TOKENIZER --url http://localhost:8000/v1 --request-count 10"
        fi
        if $INSTALL_LMCACHE; then
            echo ""
            echo "• LMCache (KV cache layer for vLLM):"
            echo "  source $LMCACHE_VENV/bin/activate"
            echo "  # Start server or use with vLLM per https://docs.lmcache.ai (MP mode recommended)"
            echo "  lmcache server --l1-size-gb 10 &"
        fi
        echo "• Useful tools (if installed): btop, lazydocker, lazygit"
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
    print_header "Ollama/vLLM + LMCache + Docker Desktop + AIPerf Full Deployment (macOS)"

    log "Target model: $TARGET_MODEL"
    log "Mode: $(if $REPORT_ONLY; then echo "REPORT ONLY"; elif $NON_INTERACTIVE; then echo "NON-INTERACTIVE"; else echo "INTERACTIVE"; fi)"
    log "Install tools: $INSTALL_TOOLS"
    log "Install vLLM: $INSTALL_VLLM"
    log "Install LMCache: $INSTALL_LMCACHE"

    # Early hard check
    if [[ "$(uname -s)" != "Darwin" ]]; then
        die "This script is intended for macOS only. Detected: $(uname -s)"
    fi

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

    # Only ensure Homebrew if we will actually need it for Docker, tools, or AIPerf+python
    local need_brew=false
    if ! command_exists brew; then
        local has_docker_app has_docker_working
        has_docker_app=$([[ -d /Applications/Docker.app ]] && echo true || echo false)
        has_docker_working=$(command_exists docker && docker info >/dev/null 2>&1 && echo true || echo false)
        if ! $has_docker_app && ! $has_docker_working; then
            need_brew=true
        fi
        if $INSTALL_TOOLS || $INSTALL_AIPERF; then
            need_brew=true
        fi
    fi
    if $need_brew; then
        ensure_homebrew
    fi

    install_docker_desktop
    install_ollama_macos
    pull_model
    if $INSTALL_VLLM; then
        install_vllm_metal
    fi
    if $INSTALL_LMCACHE; then
        install_lmcache_macos
    fi
    setup_aiperf
    install_useful_tools

    generate_deployment_report

    echo ""
    success "Deployment completed in $(( $(date +%s) - START_TIME )) seconds."

    if $NEED_RESTART_DOCKER; then
        echo ""
        warn "Docker Desktop may need attention:"
        warn "  - If this was a first-time install, open Docker Desktop, accept the license, and wait for the engine."
        warn "  - Otherwise, ensure the app is running so 'docker info' succeeds."
    fi
    echo ""
    info "Next: Run the validation script:"
    echo "  ./validate-ollama-aiperf-macos.sh --with-benchmark"
    echo ""
    info "Activate AIPerf venv (if installed): source $VENV_DIR/bin/activate"
}

main "$@"
