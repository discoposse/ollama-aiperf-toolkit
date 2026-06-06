#!/bin/bash
#
# install.sh
#
# Interactive menu-based installer for the Ollama/vLLM + LMCache + AIPerf Toolkit.
# Supports complete, partial, reinstall, validation flows.
# Detects platform and delegates to platform-specific scripts with appropriate flags.
#
# Usage:
#   chmod +x install.sh
#   ./install.sh
#
# Or non-menu: pass args like --complete --yes etc (future extension).
#

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

log()   { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success() { echo -e "${GREEN}✓${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠${NC} $*"; }
error() { echo -e "${RED}✗${NC} $*" >&2; }

print_header() {
    echo ""
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}$*${NC}"
    echo -e "${BOLD}${BLUE}══════════════════════════════════════════════════════════════════${NC}"
}

# Detect platform
detect_platform() {
    local os
    os=$(uname -s)
    if [[ "$os" == "Darwin" ]]; then
        echo "macos"
        return
    fi
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        if [[ "${ID:-}" == "ubuntu" || "${ID_LIKE:-}" =~ debian ]]; then
            echo "ubuntu"
            return
        elif [[ "${ID:-}" == "arch" || -n "${OMARCHY:-}" || -d "$HOME/.local/share/omarchy" ]]; then
            echo "omarchy"
            return
        fi
    fi
    echo "unknown"
}

PLATFORM=$(detect_platform)
case "$PLATFORM" in
    macos)   SCRIPT_DIR="scripts/macos" ; FULL_SCRIPT="macos-aiperf-full-setup.sh" ; SETUP_SCRIPT="setup-ollama-aiperf-macos.sh" ; VALIDATE_SCRIPT="validate-ollama-aiperf-macos.sh" ;;
    ubuntu)  SCRIPT_DIR="scripts/ubuntu" ; FULL_SCRIPT="setup-ollama-aiperf.sh" ; SETUP_SCRIPT="setup-ollama-aiperf.sh" ; VALIDATE_SCRIPT="validate-ollama-aiperf.sh" ;;
    omarchy) SCRIPT_DIR="scripts/omarchy" ; FULL_SCRIPT="omarchy-aiperf-full-setup.sh" ; SETUP_SCRIPT="setup-ollama-aiperf-omarchy.sh" ; VALIDATE_SCRIPT="validate-ollama-aiperf-omarchy.sh" ;;
    *)       error "Unsupported platform: $PLATFORM. Supported: macOS, Ubuntu, Omarchy/Arch."; exit 1 ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$REPO_ROOT" || true

show_main_menu() {
    print_header "Ollama / vLLM / LMCache + AIPerf Toolkit - Installer Menu"
    echo "Platform detected: $PLATFORM"
    echo "Working in: $REPO_ROOT/$SCRIPT_DIR"
    echo ""
    echo "Choose an action:"
    echo "  1) Complete install (Ollama + vLLM + LMCache + AIPerf + tools) [recommended for most]"
    echo "  2) Partial / Custom install (select components: Ollama, vLLM, LMCache, AIPerf, tools)"
    echo "  3) Reinstall / Update specific components"
    echo "  4) Validation + optional benchmark only (supports --engine vllm)"
    echo "  5) Preflight / status check only"
    echo "  6) Show quick start commands & examples (incl. LMCache + vLLM)"
    echo "  7) Exit"
    echo ""
}

run_complete() {
    log "Running complete install for $PLATFORM..."
    pushd "$SCRIPT_DIR" >/dev/null || return
    chmod +x "$FULL_SCRIPT" 2>/dev/null || true
    # Use --yes for non-interactive where possible; user can ctrl-c
    ./"$FULL_SCRIPT" --yes --with-aiperf --install-tools --with-vllm --with-lmcache
    popd >/dev/null || true
    success "Complete install finished. Now run validation (option 4) after any manual steps (e.g. start Docker/vLLM/LMCache server)."
}

run_partial() {
    print_header "Partial / Custom Install"
    echo "Select components to include (y/n for each):"
    local with_ollama=true with_vllm=false with_lmcache=false with_aiperf=false with_tools=false

    read -r -p "Include Ollama? [Y/n] " ans; [[ "$ans" =~ ^[Nn]$ ]] && with_ollama=false
    read -r -p "Include vLLM (vllm-metal on mac)? [y/N] " ans; [[ "$ans" =~ ^[Yy]$ ]] && with_vllm=true
    read -r -p "Include LMCache (cli on mac, full on linux)? [y/N] " ans; [[ "$ans" =~ ^[Yy]$ ]] && with_lmcache=true
    read -r -p "Include AIPerf? [Y/n] " ans; [[ "$ans" =~ ^[Nn]$ ]] && with_aiperf=false || with_aiperf=true
    read -r -p "Include extra tools (btop etc)? [y/N] " ans; [[ "$ans" =~ ^[Yy]$ ]] && with_tools=true

    pushd "$SCRIPT_DIR" >/dev/null || return
    chmod +x "$FULL_SCRIPT" 2>/dev/null || true

    local args=("--yes")
    $with_aiperf && args+=("--with-aiperf")
    $with_tools && args+=("--install-tools")
    $with_vllm && args+=("--with-vllm")
    $with_lmcache && args+=("--with-lmcache")

    log "Running with args: ${args[*]}"
    ./"$FULL_SCRIPT" "${args[@]}"
    popd >/dev/null || true
    success "Partial install done."
}

run_reinstall() {
    print_header "Reinstall / Update"
    echo "This will re-run the platform setup (use --force if needed)."
    pushd "$SCRIPT_DIR" >/dev/null || return
    chmod +x "$FULL_SCRIPT" 2>/dev/null || true
    read -r -p "Add --force ? [y/N] " ans
    local extra=""
    [[ "$ans" =~ ^[Yy]$ ]] && extra="--force"
    ./"$FULL_SCRIPT" --yes --with-aiperf --install-tools --with-vllm --with-lmcache $extra
    popd >/dev/null || true
}

run_validate() {
    print_header "Validation"
    pushd "$SCRIPT_DIR" >/dev/null || return
    chmod +x "$VALIDATE_SCRIPT" 2>/dev/null || true
    read -r -p "Run with benchmark? [y/N] " ans
    local bflag=""
    [[ "$ans" =~ ^[Yy]$ ]] && bflag="--with-benchmark"
    read -r -p "Engine (ollama/vllm) [default ollama]: " eng
    if [[ -n "$eng" ]]; then
        ./"$VALIDATE_SCRIPT" $bflag --engine "$eng"
    else
        ./"$VALIDATE_SCRIPT" $bflag
    fi
    popd >/dev/null || true
}

run_preflight() {
    print_header "Preflight / Status"
    pushd "$SCRIPT_DIR" >/dev/null || return
    chmod +x "$SETUP_SCRIPT" 2>/dev/null || true
    ./"$SETUP_SCRIPT" --report-only || true
    popd >/dev/null || true
    echo ""
    log "You can also run the validate script for more checks."
}

show_examples() {
    print_header "Quick Commands & LMCache Notes"
    cat <<EOF
Platform: $PLATFORM

Common flows (cd to scripts/$PLATFORM first):
  # Complete with everything
  ./$FULL_SCRIPT --yes --with-aiperf --install-tools --with-vllm --with-lmcache

  # vLLM + LMCache focused
  ./$FULL_SCRIPT --yes --with-vllm --with-lmcache --with-aiperf

  # Validation
  ./$VALIDATE_SCRIPT --with-benchmark --engine vllm

LMCache notes (see https://docs.lmcache.ai ):
  - macOS: installs lmcache-cli (for remote LMCache servers / benchmarking). Full LMCache needs Linux + CUDA + vLLM.
  - Linux: pip install lmcache (in vLLM env recommended). Use 'lmcache server' + vllm --kv-transfer-config '{"kv_connector":"LMCacheMPConnector", "kv_role":"kv_both"}'
  - Docker: docker pull lmcache/vllm-openai (or cu129 variant)
  - After install, activate the lmcache venv and use 'lmcache' CLI or python -c "import lmcache"

See README.md, examples/benchmark-examples.sh, and the validate scripts for ENGINE= vllm / lmcache usage.

For vLLM-metal on mac: source ~/.venv-vllm-metal/bin/activate ; vllm serve <model> --port 8000
For LMCache on mac: source ~/.venv-lmcache/bin/activate ; lmcache ...

EOF
}

main_menu() {
    while true; do
        show_main_menu
        read -r -p "Enter choice [1-7]: " choice
        case $choice in
            1) run_complete ;;
            2) run_partial ;;
            3) run_reinstall ;;
            4) run_validate ;;
            5) run_preflight ;;
            6) show_examples ;;
            7) echo "Goodbye!"; exit 0 ;;
            *) warn "Invalid choice." ;;
        esac
        echo ""
        read -r -p "Press Enter to return to menu..." _
    done
}

main_menu "$@"
