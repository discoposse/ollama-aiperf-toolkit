# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Added
- Initial public release of the Ollama + AIPerf Deployment Toolkit
- Full support for **Ubuntu** (with Snap conflict handling)
- Full support for **Omarchy Linux** (Arch + Hyprland) with environment awareness
- One-command orchestrator (`omarchy-aiperf-full-setup.sh`)
- Rich pre-flight diagnostics and validation scripts
- Optional AIPerf installation + useful monitoring tools (`btop`, `lazydocker`, etc.)
- **vLLM support** (especially `--with-vllm` on macOS using vllm-metal; ENGINE=vllm / URL overrides in validate + examples for advanced aiperf tuning beyond Ollama)
- **LMCache support** (`--with-lmcache`; macOS gets lmcache-cli, Linux gets full for vLLM KV cache offloading/sharing per docs.lmcache.ai; integrated in setups + menu)
- **Interactive menu-based install flow** (`./install.sh`): complete install, partial/custom (choose Ollama/vLLM/LMCache/AIPerf/tools), reinstall, validation, preflight etc. Platform-aware.
- Comprehensive documentation and examples
- MIT license and contribution guidelines

### Changed
- Organized into a clean, GitHub-ready repository structure

---

## [0.1.0] - 2026-05-29

### Added
- First internal version of the scripts developed for real-world use
- Separate toolkits for Ubuntu and Omarchy environments
- Post-install validation with optional light benchmarking

[Unreleased]: https://github.com/discoposse/ollama-aiperf-toolkit/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/discoposse/ollama-aiperf-toolkit/releases/tag/v0.1.0
