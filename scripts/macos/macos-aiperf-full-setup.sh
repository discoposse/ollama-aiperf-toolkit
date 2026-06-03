#!/bin/bash
#
# macos-aiperf-full-setup.sh
#
# One-Command Orchestrator for macOS
#
# This is the easiest and recommended way to set up Ollama + Docker Desktop + AIPerf
# on macOS (Apple Silicon strongly preferred).
#
# It calls the individual scripts in the correct order and provides
# clear guidance around Docker Desktop first-launch requirements.
#
# Usage:
#   ./macos-aiperf-full-setup.sh --yes --with-aiperf --install-tools
#   ./macos-aiperf-full-setup.sh --help
#
# After running:
#   - Open Docker Desktop (first time only: accept license, wait for engine)
#   - Ollama app will be in menu bar
#   - Then run validation

set -euo pipefail

# =============================================================================
# CONFIG
# =============================================================================
DEPLOY_SCRIPT="./setup-ollama-aiperf-macos.sh"
VALIDATE_SCRIPT="./validate-ollama-aiperf-macos.sh"

NON_INTERACTIVE=false
WITH_AIPERF=false
INSTALL_TOOLS=false
RUN_VALIDATION=true
SKIP_MODEL=false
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
        --skip-validation) RUN_VALIDATION=false; shift ;;
        --skip-model) SKIP_MODEL=true; shift ;;
        -h|--help)
            cat <<EOF
macOS One-Command Full Setup for Ollama + Docker Desktop + AIPerf

Usage: $(basename "$0") [options]

Options:
  -y, --yes               Non-interactive mode
  --with-aiperf           Install Python venv + AIPerf
  --install-tools         Install useful tools via Homebrew (btop, lazydocker, lazygit)
  --skip-validation       Do not run the validator at the end
  --skip-model            Do not pull the default model during setup
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Override the model (default: granite4:350m)
  TOKENIZER=...           Override the HF tokenizer repo (e.g. Qwen/Qwen2.5-7B-Instruct)

Examples:
  ./macos-aiperf-full-setup.sh --yes --with-aiperf --install-tools
  TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./macos-aiperf-full-setup.sh --yes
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
    print_header "macOS - One-Command Ollama + Docker Desktop + AIPerf Setup"

    log "Target model: $TARGET_MODEL"
    log "Install AIPerf: $WITH_AIPERF"
    log "Install extra tools: $INSTALL_TOOLS"

    if [[ ! -x "$DEPLOY_SCRIPT" ]]; then
        error "Deployment script not found or not executable: $DEPLOY_SCRIPT"
        exit 1
    fi

    # Build arguments for the deployment script
    DEPLOY_ARGS=()
    $NON_INTERACTIVE && DEPLOY_ARGS+=("--yes")
    $WITH_AIPERF && DEPLOY_ARGS+=("--with-aiperf")
    $INSTALL_TOOLS && DEPLOY_ARGS+=("--install-tools")
    $SKIP_MODEL && DEPLOY_ARGS+=("--skip-model")

    echo ""
    log "Starting deployment..."
    # Pass TARGET_MODEL and TOKENIZER via env so the child script picks them up
    TARGET_MODEL="$TARGET_MODEL" TOKENIZER="${TOKENIZER:-}" "$DEPLOY_SCRIPT" "${DEPLOY_ARGS[@]}"

    echo ""
    print_header "Docker Desktop Notes (macOS)"

    echo "  Since you may already have a full Docker Desktop installation (DMG drag, cask, etc.):"
    echo "  - If Docker was newly installed by the script (or this is its very first launch ever):"
    echo "      1. Open Docker Desktop from /Applications (or Spotlight)"
    echo "      2. Accept the license agreement when prompted"
    echo "      3. Wait for the Docker engine to fully start (whale icon, green status)"
    echo ""
    echo "  - If you already had the full Docker Desktop installed, just ensure the app is running"
    echo "    so that 'docker info' and container commands work."
    echo ""
    echo "  Ollama was installed via the official app and should already be running"
    echo "  (look for the Ollama llama icon in the menu bar)."
    echo ""
    echo "  You generally do NOT need to log out on macOS."
    echo "  If CLI commands are missing, restart your terminal."
    echo ""

    if ! $NON_INTERACTIVE; then
        echo ""
        if ! confirm "Have you started Docker Desktop and confirmed the engine is running?"; then
            warn "Skipping validation step. You can run it manually later:"
            echo "    $VALIDATE_SCRIPT --with-benchmark"
            exit 0
        fi
    else
        warn "Running in non-interactive mode."
        warn "Please ensure Docker Desktop is running before heavy benchmarks."
    fi

    # Run validation if requested
    if $RUN_VALIDATION && [[ -x "$VALIDATE_SCRIPT" ]]; then
        echo ""
        print_header "Running Post-Install Validation"

        VALIDATE_ARGS=()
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

        "$VALIDATE_SCRIPT" "${VALIDATE_ARGS[@]}"
    fi

    echo ""
    print_header "Setup Complete"

    success "macOS + Ollama + Docker Desktop + AIPerf environment is ready."
    echo ""
    echo "Next steps:"
    echo "  1. If Docker Desktop is not yet running, launch it and wait for the engine."
    echo "  2. Activate the venv (if installed):"
    echo "       source ~/venv/bin/activate"
    echo "  3. Run benchmarks using the examples in the README."
    echo ""
    echo "Useful commands:"
    echo "  ./validate-ollama-aiperf-macos.sh --with-benchmark"
    echo "  ollama list"
    echo "  docker info"
    echo ""
    echo "Tips:"
    echo "  - Keep the Ollama menu bar app running."
    echo "  - On Apple Silicon Macs, performance is excellent."
    echo ""
}

main "$@"
