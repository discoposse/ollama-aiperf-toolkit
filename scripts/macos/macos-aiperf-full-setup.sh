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
macOS One-Command Full Setup for Ollama + Docker Desktop + AIPerf

Usage: $(basename "$0") [options]

Options:
  -y, --yes               Non-interactive mode
  --with-aiperf           Install Python venv + AIPerf
  --install-tools         Install useful tools via Homebrew (btop, lazydocker, lazygit)
  --with-vllm             Install vLLM (vllm-metal on Apple Silicon) for advanced aiperf tuning options not available with Ollama
  --with-lmcache          Install LMCache (lmcache-cli on macOS; full for vLLM KV offloading on Linux CUDA)
  --skip-validation       Do not run the validator at the end
  --skip-model            Do not pull the default model during setup
  -h, --help              Show this help

Environment variables:
  TARGET_MODEL=...        Override the model (default: granite4:350m)
  TOKENIZER=...           Override the HF tokenizer repo (e.g. Qwen/Qwen2.5-7B-Instruct)

Examples:
  ./macos-aiperf-full-setup.sh --yes --with-aiperf --install-tools
  ./macos-aiperf-full-setup.sh --yes --with-vllm
  ./macos-aiperf-full-setup.sh --yes --with-vllm --with-lmcache
  TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./macos-aiperf-full-setup.sh --yes
  # vLLM + aiperf for more server-side tuning knobs:
  ./macos-aiperf-full-setup.sh --yes --with-vllm --with-aiperf
  # With LMCache for KV cache reuse with vLLM:
  ./macos-aiperf-full-setup.sh --yes --with-vllm --with-lmcache --with-aiperf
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
    print_header "macOS - One-Command Ollama/vLLM + LMCache + Docker Desktop + AIPerf Setup"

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
    echo "  If you used --with-vllm, vLLM Metal is installed separately (use its venv to run 'vllm serve')."
    echo "  If you used --with-lmcache, LMCache CLI is in ~/.venv-lmcache (full features best on Linux CUDA + vLLM)."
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
        # IMPORTANT: Do not pass --engine vllm here even if WITH_VLLM.
        # vLLM (vllm serve) is started *manually* by the user after setup (unlike Ollama.app which auto-starts).
        # Auto-validation here targets the always-running Ollama + Docker + AIPerf stack.
        # After you manually `source ~/.venv-vllm-metal/bin/activate && vllm serve <hf-model> --port 8000`,
        # you can re-run: ./validate-ollama-aiperf-macos.sh --engine vllm [--with-benchmark]
        if $WITH_VLLM; then
            log "vLLM Metal CLI installed to venv. Start server manually when ready, then validate with --engine vllm."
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

    success "macOS + Ollama/vLLM + Docker Desktop + AIPerf environment is ready."
    echo ""
    echo "Next steps:"
    echo "  1. If Docker Desktop is not yet running, launch it and wait for the engine."
    echo "  2. Activate the venv (if installed):"
    echo "       source ~/venv/bin/activate"
    echo "  3. If you installed vLLM: source ~/.venv-vllm-metal/bin/activate ; vllm serve <model> --port 8000"
    echo "  4. If LMCache: source ~/.venv-lmcache/bin/activate ; see lmcache server + vLLM connector config"
    echo "  5. Run benchmarks using the examples in the README (use correct --url for ollama vs vllm)."
    echo ""
    echo "Useful commands:"
    echo "  ./validate-ollama-aiperf-macos.sh --with-benchmark"
    echo "  ollama list"
    echo "  docker info"
    if $WITH_VLLM; then
        echo "  # vLLM (after activate): vllm serve ..."
    fi
    if $WITH_LMCACHE; then
        echo "  # LMCache (after activate): lmcache server ..."
    fi
    echo ""
    echo "Tips:"
    echo "  - Keep the Ollama menu bar app running (unless using vLLM exclusively)."
    echo "  - On Apple Silicon Macs, performance is excellent."
    echo "  - Use vLLM (--with-vllm) when you need more inference server tuning options than Ollama exposes for aiperf."
    echo ""
}

main "$@"
