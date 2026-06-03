#!/bin/bash
#
# omarchy-aiperf-full-setup.sh
#
# One-Command Orchestrator for Omarchy Linux
#
# This is the easiest and recommended way to set up Ollama + AIPerf
# on Omarchy (Arch Linux + Hyprland) machines.
#
# It calls the individual scripts in the correct order and provides
# clear guidance around the required logout step.
#
# Usage:
#   ./omarchy-aiperf-full-setup.sh --yes --with-aiperf --install-tools
#   ./omarchy-aiperf-full-setup.sh --help
#

set -euo pipefail

# =============================================================================
# CONFIG
# =============================================================================
DEPLOY_SCRIPT="./setup-ollama-aiperf-omarchy.sh"
VALIDATE_SCRIPT="./validate-ollama-aiperf-omarchy.sh"

NON_INTERACTIVE=false
WITH_AIPERF=false
INSTALL_TOOLS=false
RUN_VALIDATION=true
SKIP_MODEL=false
WITH_VLLM=false
WITH_LMCACHE=false
TARGET_MODEL="${TARGET_MODEL:-granite4:350m}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

# =============================================================================
# HELPERS
# =============================================================================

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

confirm() {
    if $NON_INTERACTIVE; then return 0; fi
    read -r -p "$1 [y/N] " response
    [[ "$response" =~ ^[Yy]$ ]]
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        -y|--yes) NON_INTERACTIVE=true; shift ;;
        --with-aiperf) WITH_AIPERF=true; shift ;;
        --install-tools) INSTALL_TOOLS=true; shift ;;
        --with-vllm) WITH_VLLM=true; shift ;;
        --with-lmcache) WITH_LMCACHE=true; shift ;;
        --skip-validation) RUN_VALIDATION=false; shift ;;
        --skip-model) SKIP_MODEL=true; shift ;;
        -h|--help)
            cat <<EOF
Omarchy One-Command Full Setup for Ollama + AIPerf

Usage: $(basename "$0") [options]

Options:
  -y, --yes               Non-interactive mode
  --with-aiperf           Install Python venv + AIPerf
  --install-tools         Install useful tools (btop, lazydocker, lazygit, nvtop)
  --skip-validation       Do not run the validator at the end
  --skip-model            Do not pull the default model during setup
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Override the model (default: granite4:350m)
  TOKENIZER=...           Override the HF tokenizer repo (e.g. Qwen/Qwen2.5-7B-Instruct)

Examples:
  ./omarchy-aiperf-full-setup.sh --yes --with-aiperf --install-tools
  TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./omarchy-aiperf-full-setup.sh --yes
EOF
            exit 0
            ;;
        *) echo "Unknown option: $1"; exit 1 ;;
    esac
done

# =============================================================================
# MAIN
# =============================================================================

main() {
    print_header "Omarchy Linux - One-Command Ollama/vLLM + LMCache + AIPerf Setup"

    log "Target model: $TARGET_MODEL"
    log "Install AIPerf: $WITH_AIPERF"
    log "Install extra tools: $INSTALL_TOOLS"
    log "Install vLLM: $WITH_VLLM"
    log "Install LMCache: $WITH_LMCACHE"

    if [[ ! -x "$DEPLOY_SCRIPT" ]]; then
        error "Deployment script not found or not executable: $DEPLOY_SCRIPT"
        exit 1
    fi

    # Build arguments for the deployment script
    DEPLOY_ARGS=()
    $NON_INTERACTIVE && DEPLOY_ARGS+=("--yes")
    $WITH_AIPERF && DEPLOY_ARGS+=("--with-aiperf")
    $INSTALL_TOOLS && DEPLOY_ARGS+=("--install-tools")
    $WITH_VLLM && DEPLOY_ARGS+=("--with-vllm")
    $WITH_LMCACHE && DEPLOY_ARGS+=("--with-lmcache")
    $SKIP_MODEL && DEPLOY_ARGS+=("--skip-model")

    echo ""
    log "Starting deployment..."
    # Pass TARGET_MODEL and TOKENIZER via env
    TARGET_MODEL="$TARGET_MODEL" TOKENIZER="${TOKENIZER:-}" "$DEPLOY_SCRIPT" "${DEPLOY_ARGS[@]}"

    echo ""
    print_header "IMPORTANT: Group Membership Refresh Required"

    warn "You were added to the 'docker' and 'ollama' groups."
    echo ""
    echo "  You MUST log out and log back in for these changes to take effect."
    echo ""
    echo "  Temporary workaround in the current shell:"
    echo "    newgrp docker && newgrp ollama"
    echo ""
    echo "  After logging back in, Docker and Ollama commands will work without sudo."

    if ! $NON_INTERACTIVE; then
        echo ""
        if ! confirm "Have you logged out and back in (or run the newgrp commands)?"; then
            warn "Skipping validation step. You can run it manually later:"
            echo "    $VALIDATE_SCRIPT --with-benchmark"
            exit 0
        fi
    else
        warn "Running in non-interactive mode."
        warn "Please log out and back in before running heavy benchmarks."
    fi

    # Run validation if requested
    if $RUN_VALIDATION && [[ -x "$VALIDATE_SCRIPT" ]]; then
        echo ""
        print_header "Running Post-Install Validation"

        VALIDATE_ARGS=()
        # Note: do not auto --engine vllm here. On Omarchy/Linux, vLLM is typically installed/started manually
        # (the --with-vllm / --with-lmcache mainly prepares LMCache and docs). Validate the base stack here;
        # use --engine vllm (and correct URL) manually after starting your vllm serve if desired.
        if $WITH_VLLM || $WITH_LMCACHE; then
            log "For vLLM/LMCache usage after setup: start your vllm server (and lmcache if used), then run validate with --engine vllm."
        fi
        if $NON_INTERACTIVE; then
            # In non-interactive mode, run a quick validation without the benchmark
            VALIDATE_ARGS+=("--quick")
        else
            echo ""
            if confirm "Run validation with a small benchmark now?"; then
                VALIDATE_ARGS+=("--with-benchmark")
            else
                VALIDATE_ARGS+=("--quick")
            fi
        fi

        if ! "$VALIDATE_SCRIPT" "${VALIDATE_ARGS[@]}"; then
            warn "Validation reported some issues (see above). Check the saved report and ensure required services are running."
        fi
    fi

    echo ""
    print_header "Setup Complete"

    success "Omarchy + Ollama + AIPerf environment is ready."
    echo ""
    echo "Next steps:"
    echo "  1. Log out and log back in if you haven't already."
    echo "  2. Activate the venv (if installed):"
    echo "       source ~/venv/bin/activate"
    echo "  3. Run benchmarks using the examples in the README."
    echo ""
    echo "Useful commands:"
    echo "  ./validate-ollama-aiperf-omarchy.sh --with-benchmark"
    echo "  omarchy update                    # Keep Omarchy up to date"
    echo ""
}

main "$@"
