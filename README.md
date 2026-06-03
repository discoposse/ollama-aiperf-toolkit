# Ollama + AIPerf Deployment Toolkit

**https://github.com/discoposse/ollama-aiperf-toolkit**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Supports Ubuntu](https://img.shields.io/badge/Ubuntu-22.04%2B-orange)](https://ubuntu.com)
[![Supports Omarchy](https://img.shields.io/badge/Omarchy-Arch%20Linux-blue)](https://omarchy.org)
[![Supports macOS](https://img.shields.io/badge/macOS-14%2B-black)](https://apple.com/macos)
[![AIPerf Compatible](https://img.shields.io/badge/AIPerf-Compatible-success)](https://github.com/ai-dynamo/aiperf)
[![Made for Developers](https://img.shields.io/badge/Made%20for-Developers%20%26%20AI%20Engineers-lightgrey)](https://github.com/discoposse/ollama-aiperf-toolkit)

A collection of well-tested, production-ready scripts to install, configure, and validate **Ollama or vLLM + Docker + AIPerf** on Linux and macOS machines.

vLLM (via vllm-metal on macOS) is supported as an alternative inference engine when you need the extra tuning knobs that aiperf can drive beyond what Ollama exposes.

This toolkit supports multiple environments:

- **Ubuntu** (including servers and desktops)
- **Omarchy Linux** (DHH’s opinionated Arch Linux + Hyprland distribution)
- **macOS** (14 Sonoma+, Apple Silicon recommended)

## Why This Exists

Setting up a reliable local inference stack for benchmarking with [AIPerf](https://github.com/ai-dynamo/aiperf) can be painful due to:

- Conflicts between Snap and official Docker/Ollama installations
- Group permission issues (`docker` / `ollama` groups)
- Missing diagnostics when things go wrong
- Different installation methods between distros

These scripts solve that by providing:

- Strong pre-flight checks (platform-aware)
- Clear, safe installation paths using official methods
- Post-install validation with optional real benchmarks
- Platform-specific awareness (Omarchy updates, macOS Docker Desktop notes, etc.)

## Supported Environments

| Distribution       | Status     | Recommended Script                          | Notes |
|--------------------|------------|---------------------------------------------|-------|
| **macOS 14+**      | ✅ Full    | `macos-aiperf-full-setup.sh` or top-level `./install.sh` (menu) | Apple Silicon; vLLM-metal + lmcache-cli |
| **Omarchy Linux**  | ✅ Full    | `omarchy-aiperf-full-setup.sh` or `./install.sh` | + LMCache for vLLM |
| **Ubuntu 22.04+**  | ✅ Full    | `setup-ollama-aiperf.sh` or `./install.sh`  | Snap handling + LMCache |
| **Other Arch**     | ✅ Good    | `setup-ollama-aiperf-omarchy.sh`            | Works on vanilla Arch |
| **Other Debian**   | ⚠️ Partial | `setup-ollama-aiperf.sh` (Ubuntu scripts)   | May need minor tweaks |
| Fedora / RHEL      | 🚧 Planned | —                                           | Contributions welcome |

## Repository Structure

```
ollama-aiperf-toolkit/
├── install.sh                 # NEW: interactive menu (complete/partial/reinstall/validate + LMCache choices)
├── README.md
├── LICENSE
├── CONTRIBUTING.md
├── docs/
│   └── OMARCHY-AIPERF-README.md
├── scripts/
│   ├── macos/
│   │   ├── macos-aiperf-full-setup.sh
│   │   ├── setup-ollama-aiperf-macos.sh
│   │   └── validate-ollama-aiperf-macos.sh
│   ├── ubuntu/
│   │   ├── setup-ollama-aiperf.sh
│   │   └── validate-ollama-aiperf.sh
│   └── omarchy/
│       ├── setup-ollama-aiperf-omarchy.sh
│       ├── validate-ollama-aiperf-omarchy.sh
│       └── omarchy-aiperf-full-setup.sh
# vLLM + LMCache support lives inside the platform scripts (and via ENGINE/URL + --with-*-lmcache in full setups)
# New recommended entrypoint: ./install.sh (interactive menu for complete/partial/reinstall/validate)
├── examples/
│   ├── README.md
│   └── benchmark-examples.sh
└── .gitignore
```

## Quick Start

### Omarchy Linux (Best Experience)

```bash
cd scripts/omarchy

# Recommended one-command setup
chmod +x omarchy-aiperf-full-setup.sh
./omarchy-aiperf-full-setup.sh --yes --with-aiperf --install-tools

# After logging out and logging back in:
./validate-ollama-aiperf-omarchy.sh --with-benchmark
```

### macOS (Apple Silicon Recommended)

```bash
cd scripts/macos

chmod +x macos-aiperf-full-setup.sh setup-ollama-aiperf-macos.sh validate-ollama-aiperf-macos.sh

# Recommended one-command setup (installs via official methods + Homebrew tools)
./macos-aiperf-full-setup.sh --yes --with-aiperf --install-tools

# For vLLM (advanced tuning) instead:
# ./macos-aiperf-full-setup.sh --yes --with-vllm --with-aiperf

# After ensuring Docker Desktop is running (first launch: accept license + wait for engine):
./validate-ollama-aiperf-macos.sh --with-benchmark
```

> **Note for macOS:** The scripts detect and respect an existing full Docker Desktop installation (whether installed via official DMG or Homebrew cask) and will not force a re-install. Docker Desktop must be running for `docker` commands and the daemon to be responsive. The first run of a new Docker Desktop install requires accepting the license in the GUI. Ollama is installed via the official app (menu bar + CLI).

### vLLM Support (for advanced aiperf tuning)

Ollama is great for simplicity, but **vLLM** exposes many more server-side tuning options (quantization, paged attention scheduling, tensor parallelism where available, etc.) that aiperf can exercise.

- **macOS (Apple Silicon):** Use `--with-vllm` (installs [vllm-metal](https://github.com/vllm-project/vllm-metal) into `~/.venv-vllm-metal`).
  ```bash
  ./macos-aiperf-full-setup.sh --yes --with-vllm --with-aiperf
  # then in another shell / after:
  source ~/.venv-vllm-metal/bin/activate
  vllm serve Qwen/Qwen2.5-7B-Instruct --port 8000
  # benchmark with correct endpoint:
  aiperf profile --model Qwen/Qwen2.5-7B-Instruct --url http://localhost:8000/v1 ...
  ```
  Requires native arm64 Python 3.12.

- **Linux:** vLLM is typically installed via `pip install vllm` (CUDA recommended; CPU is possible but limited). You can pass `ENGINE=vllm URL=http://localhost:8000/v1` to validation/examples, or start the server manually.

- Validation and examples understand `--engine vllm` / `ENGINE=vllm` (defaults to correct port+path) and `--url` override.

See `examples/benchmark-examples.sh` and the validate scripts for ENGINE handling.

### LMCache Support (KV cache offloading & sharing for vLLM)

**LMCache** (https://docs.lmcache.ai) sits in front of vLLM (or SGLang) to reuse KV caches across prompts/requests/sessions, dramatically reducing TTFT and GPU usage for RAG, multi-turn chat, etc.

- **Install via toolkit**: Use `--with-lmcache` (or the new menu `./install.sh`).
  - **macOS**: Installs `lmcache-cli` (lightweight, no CUDA; good for talking to remote LMCache servers or benchmarking).
  - **Linux (Ubuntu/Omarchy)**: Installs full `lmcache` (CUDA recommended; matches your vLLM/torch). Supports `lmcache server` + vLLM connectors.
- **Usage with vLLM** (MP mode recommended):
  ```
  # Terminal 1
  lmcache server --l1-size-gb 20 --chunk-size 256
  # Terminal 2
  vllm serve <model> --port 8000 --kv-transfer-config \
    '{"kv_connector":"LMCacheMPConnector", "kv_role":"kv_both"}'
  ```
  See quickstart in the LMCache docs for in-process mode, config via LMCACHE_* env or YAML, and Docker images (lmcache/vllm-openai).
- **Compatibility**: Check the matrix in the LMCache docs (vLLM 0.16+ etc.). Use matching CUDA wheels.
- **In this toolkit**: Validation/examples can target the vLLM endpoint as before; LMCache is transparent to aiperf once the serving stack uses it. Use for advanced perf testing of cache hit rates etc.

After install, activate the lmcache venv (`~/.venv-lmcache`) and run `lmcache` or `python -c "import lmcache"`.

### Ubuntu / Debian-based Systems

```bash
cd scripts/ubuntu

chmod +x setup-ollama-aiperf.sh validate-ollama-aiperf.sh
./setup-ollama-aiperf.sh --yes --with-aiperf

# After logging out and logging back in:
./validate-ollama-aiperf.sh --with-benchmark
```

> **Tip:** Run any script with `--help` to see all available options.
>
> **New**: Try the interactive menu for all flows:
>   `./install.sh`   (from repo root; chooses complete/partial/reinstall/validate, handles LMCache etc.)

## Features

- **Rich pre-flight diagnostics** (OS, resources, port conflicts, existing installs) — platform-aware for Linux and macOS
- **Official installation methods only** (no Snap Docker/Ollama)
- **Automatic user group management** (Linux); macOS uses Docker Desktop + Ollama.app permission model (no groups needed)
- **Optional AIPerf installation** in a Python virtualenv (AIPerf requires Python 3.10–3.13; scripts will select or install a compatible interpreter where possible)
- **vLLM support** ( `--with-vllm` on macOS installs vllm-metal; Linux via pip; aiperf examples + validate understand the different endpoint)
- **LMCache support** (`--with-lmcache`; macOS cli, Linux full for vLLM KV cache; menu-driven install)
- **Useful tooling** (`btop`, `lazydocker`, `lazygit`; platform-appropriate on macOS via Homebrew)
- **Platform-specific awareness** (Omarchy update recommendations, macOS Docker Desktop notes, Apple Silicon detection)
- **Validation scripts** with optional real light benchmarks
- **Detailed reports** saved to `~/aiperf-*-report-*.txt`

## Documentation

- [Omarchy Detailed Guide](docs/OMARCHY-AIPERF-README.md) — Comprehensive instructions, troubleshooting, and Omarchy-specific tips.

## Supported Models (Default)

The scripts default to `granite4:350m` with the matching Granite tokenizer (`ibm-granite/granite-4.0-micro`).

You can override for other models (e.g. Qwen). **The tokenizer must be a valid Hugging Face repository ID** (not the Ollama tag):

```bash
# Qwen2.5 example
TARGET_MODEL="qwen2.5:7b" TOKENIZER="Qwen/Qwen2.5-7B-Instruct" ./setup-... --yes

# Qwen3.6-35B-A3B example (common for qwen3.6:35b Ollama tags)
TARGET_MODEL="qwen3.6:35b" TOKENIZER="Qwen/Qwen3.6-35B-A3B" ./setup-... --yes
```

**Tip:** If you get "Failed to load tokenizer", you can fall back with:

```bash
aiperf profile ... --use-server-token-count
```

(This uses server-reported counts instead of client-side tokenization.)

See `examples/benchmark-examples.sh` for more.

## Contributing

Pull requests and improvements are welcome. Areas of interest:

- Support for additional distributions (Fedora, Rocky, etc.)
- More benchmark examples
- GPU/CUDA automation
- Integration with `omarchy` update system

## Contributing

We welcome contributions! See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

Common contribution areas:
- Adding support for new distributions (Fedora, Rocky, etc.)
- Additional benchmark examples and recipes
- GPU/CUDA automation improvements
- Better Omarchy integration

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

---

**Ready to get started?**

Pick the folder under `scripts/` that matches your platform and run the setup script with `--help` to explore the options.

- All users: start with top-level `./install.sh` (interactive menu for complete/partial installs including LMCache, reinstalls, validation)
- macOS users: `scripts/macos/macos-aiperf-full-setup.sh --help` (add `--with-vllm --with-lmcache`)
- Omarchy users: see the [detailed Omarchy guide](docs/OMARCHY-AIPERF-README.md) and `scripts/omarchy/omarchy-aiperf-full-setup.sh`
- Ubuntu: `scripts/ubuntu/setup-ollama-aiperf.sh --help` (LMCache via --with-lmcache)
# ollama-aiperf-toolkit-
