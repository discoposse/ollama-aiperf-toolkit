# Ollama + AIPerf Deployment Toolkit

**https://github.com/discoposse/ollama-aiperf-toolkit**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Supports Ubuntu](https://img.shields.io/badge/Ubuntu-22.04%2B-orange)](https://ubuntu.com)
[![Supports Omarchy](https://img.shields.io/badge/Omarchy-Arch%20Linux-blue)](https://omarchy.org)
[![AIPerf Compatible](https://img.shields.io/badge/AIPerf-Compatible-success)](https://github.com/ai-dynamo/aiperf)
[![Made for Developers](https://img.shields.io/badge/Made%20for-Developers%20%26%20AI%20Engineers-lightgrey)](https://github.com/discoposse/ollama-aiperf-toolkit)

A collection of well-tested, production-ready scripts to install, configure, and validate **Ollama + Docker + AIPerf** on Linux machines.

This toolkit supports two popular environments:

- **Ubuntu** (including servers and desktops)
- **Omarchy Linux** (DHH’s opinionated Arch Linux + Hyprland distribution)

## Why This Exists

Setting up a reliable local inference stack for benchmarking with [AIPerf](https://github.com/ai-dynamo/aiperf) can be painful due to:

- Conflicts between Snap and official Docker/Ollama installations
- Group permission issues (`docker` / `ollama` groups)
- Missing diagnostics when things go wrong
- Different installation methods between distros

These scripts solve that by providing:

- Strong pre-flight checks
- Clear, safe installation paths using official methods
- Post-install validation with optional real benchmarks
- Omarchy-specific awareness and recommendations

## Supported Environments

| Distribution       | Status     | Recommended Script                          | Notes |
|--------------------|------------|---------------------------------------------|-------|
| **Omarchy Linux**  | ✅ Full    | `omarchy-aiperf-full-setup.sh`              | Best support + extra tooling |
| **Ubuntu 22.04+**  | ✅ Full    | `setup-ollama-aiperf.sh`                    | Includes Snap conflict handling |
| **Other Arch**     | ✅ Good    | `setup-ollama-aiperf-omarchy.sh`            | Works on vanilla Arch |
| **Other Debian**   | ⚠️ Partial | `setup-ollama-aiperf.sh` (Ubuntu scripts)   | May need minor tweaks |
| Fedora / RHEL      | 🚧 Planned | —                                           | Contributions welcome |

## Repository Structure

```
ollama-aiperf-toolkit/
├── README.md
├── LICENSE
├── CONTRIBUTING.md
├── docs/
│   └── OMARCHY-AIPERF-README.md
├── scripts/
│   ├── ubuntu/
│   │   ├── setup-ollama-aiperf.sh
│   │   └── validate-ollama-aiperf.sh
│   └── omarchy/
│       ├── setup-ollama-aiperf-omarchy.sh
│       ├── validate-ollama-aiperf-omarchy.sh
│       └── omarchy-aiperf-full-setup.sh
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

### Ubuntu / Debian-based Systems

```bash
cd scripts/ubuntu

chmod +x setup-ollama-aiperf.sh validate-ollama-aiperf.sh
./setup-ollama-aiperf.sh --yes --with-aiperf

# After logging out and logging back in:
./validate-ollama-aiperf.sh --with-benchmark
```

> **Tip:** Run any script with `--help` to see all available options.

## Features

- **Rich pre-flight diagnostics** (OS, resources, port conflicts, existing installs)
- **Official installation methods only** (no Snap Docker/Ollama)
- **Automatic user group management**
- **Optional AIPerf installation** in a Python virtualenv
- **Useful tooling** (`btop`, `lazydocker`, `lazygit`, `nvtop`)
- **Omarchy-specific awareness** (update recommendations, environment detection)
- **Validation scripts** with optional real light benchmarks
- **Detailed reports** saved to `~/aiperf-*-report-*.txt`

## Documentation

- [Omarchy Detailed Guide](docs/OMARCHY-AIPERF-README.md) — Comprehensive instructions, troubleshooting, and Omarchy-specific tips.

## Supported Models (Default)

The scripts default to `granite4:350m` with the matching Granite tokenizer. You can override this easily:

```bash
TARGET_MODEL="qwen2.5:7b" ./setup-... --yes
```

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

Pick the folder under `scripts/` that matches your distribution and run the setup script with `--help` to explore the options.

For Omarchy users, we recommend starting with the [detailed Omarchy guide](docs/OMARCHY-AIPERF-README.md).
# ollama-aiperf-toolkit-
