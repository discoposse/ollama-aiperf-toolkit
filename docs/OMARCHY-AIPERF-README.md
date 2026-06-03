# Omarchy + Ollama + AIPerf Setup Guide

This repository contains a complete, production-quality toolkit for setting up and validating **Ollama + Docker + AIPerf** on **Omarchy Linux** (DHH’s opinionated Arch Linux + Hyprland distribution) and other Arch-based systems.

## Scripts Overview

| Script | Purpose | When to Use |
|--------|---------|-------------|
| `setup-ollama-aiperf-omarchy.sh` | Full deployment with rich pre-flight checks and final report | First-time or clean setup on Omarchy/Arch |
| `validate-ollama-aiperf-omarchy.sh` | Post-install health check + optional light benchmark | After deployment or on existing installs |
| `omarchy-aiperf-full-setup.sh` | One-command orchestrator (recommended) | Easiest way to get everything running |
| `OMARCHY-AIPERF-README.md` | This document | Reference |

---

## Recommended Workflow (Easiest Path)

```bash
# 1. Make the orchestrator executable
chmod +x omarchy-aiperf-full-setup.sh

# 2. Run the full setup (non-interactively + install AIPerf + useful tools)
./omarchy-aiperf-full-setup.sh --yes --with-aiperf --install-tools

# 3. Log out and log back in (or run the group refresh command shown)
#    This is required for `docker` and `ollama` commands to work without sudo.

# 4. (Optional but recommended) Run validation with a light benchmark
./validate-ollama-aiperf-omarchy.sh --with-benchmark
```

---

## Individual Script Usage

### 1. Deployment Script

```bash
./setup-ollama-aiperf-omarchy.sh --help
```

Common options:
- `--yes` / `-y` — Non-interactive mode
- `--with-aiperf` — Install Python venv + AIPerf
- `--install-tools` — Install useful monitoring tools (`btop`, `lazydocker`, etc.)
- `--report-only` — Dry run / pre-flight checks only
- `--skip-model` — Do not pull the default model

**Example (full featured):**
```bash
TARGET_MODEL="qwen3.6:35b" TOKENIZER="Qwen/Qwen3.6-35B-A3B" ./setup-ollama-aiperf-omarchy.sh --yes --with-aiperf --install-tools
```

### 2. Validation Script (Omarchy Edition)

```bash
./validate-ollama-aiperf-omarchy.sh --help
```

Options:
- `--with-benchmark`, `-b` — Run a small 3-request real benchmark
- `--quick`, `-q` — Skip benchmark
- `--verbose`, `-v` — Show extra detail

**Example:**
```bash
./validate-ollama-aiperf-omarchy.sh --with-benchmark
```

### 3. One-Command Orchestrator (Recommended)

```bash
./omarchy-aiperf-full-setup.sh --help
```

This script:
- Runs the deployment script
- Clearly warns about the required logout step
- Offers to immediately run the validator afterward

---

## Installed Components

The scripts will set up:

- **Docker** (official via `pacman`)
- **Ollama** (official install script + systemd service)
- **AIPerf** (optional, in a Python venv)
- **Useful tools** (when using `--install-tools`):
  - `btop` (modern resource monitor)
  - `lazydocker` (beautiful Docker TUI)
  - `lazygit` (if not already present)
  - `nvtop` (NVIDIA GPU monitoring, if an NVIDIA card is detected)

---

## Omarchy-Specific Notes

- After making changes (especially installing new packages), it is recommended to run:
  ```bash
  omarchy update
  ```
  or use the menu: **Super + Alt + Space → Update**

- Omarchy uses **Hyprland** (Wayland). This has no negative impact on Ollama or AIPerf performance.

- The `omarchy` command and menu system are detected automatically. Reports will include Omarchy-specific update recommendations when Omarchy is present.

---

## Post-Setup AIPerf Examples

```bash
# Activate the venv (if you used --with-aiperf)
source ~/venv/bin/activate

# Basic benchmark (Granite default)
aiperf profile \
  --model "granite4:350m" \
  --streaming \
  --endpoint-type chat \
  --tokenizer "ibm-granite/granite-4.0-micro" \
  --url http://localhost:11434 \
  --request-count 10

# Qwen example (use the correct HF tokenizer repo for your model)
aiperf profile \
  --model "qwen2.5:7b" \
  --streaming \
  --endpoint-type chat \
  --tokenizer "Qwen/Qwen2.5-7B-Instruct" \
  --url http://localhost:11434 \
  --request-count 10

# If tokenizer load fails for a model (e.g. some Qwen variants):
#   add --use-server-token-count
# (uses Ollama's token counts; disables some synthetic prompt features)
```

---

## Troubleshooting

**"docker: permission denied" or "ollama: command not found"**
- You need to log out and back in after the scripts add you to the `docker` and `ollama` groups.
- Temporary workaround in current shell: `newgrp docker && newgrp ollama`

**Port 11434 already in use**
- Another Ollama instance (Snap, Docker container, or previous install) is running.
- Use `./setup-... --report-only` to diagnose.

**Model pull is very slow**
- This is normal on CPU-only machines. Consider using a smaller model for initial testing.

---

## Files in This Toolkit

- `setup-ollama-aiperf-omarchy.sh` — Main deployment script
- `validate-ollama-aiperf-omarchy.sh` — Validation + smoke test
- `omarchy-aiperf-full-setup.sh` — One-command orchestrator
- `OMARCHY-AIPERF-README.md` — This guide

---

## License & Credits

These scripts were developed to support reliable AIPerf benchmarking on Omarchy Linux.

They follow the same philosophy as Omarchy itself: **opinionated but practical**, with excellent diagnostics and clear reporting.

For questions or improvements, feel free to extend the scripts as needed.

---

**Ready to go?** Just run:

```bash
chmod +x omarchy-aiperf-full-setup.sh
./omarchy-aiperf-full-setup.sh --yes --with-aiperf --install-tools
```

Then log out, log back in, and validate. Happy benchmarking!
