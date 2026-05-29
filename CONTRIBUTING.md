# Contributing to Ollama + AIPerf Toolkit

Thank you for your interest in contributing!

## Ways to Contribute

- Report bugs or suggest improvements via GitHub Issues
- Submit pull requests with new distribution support, better diagnostics, or documentation improvements
- Share real-world usage feedback (especially on Omarchy or other Arch-based systems)

## Development Guidelines

- Keep scripts as portable and distribution-aware as possible
- Prefer clear error messages and pre-flight checks over silent failures
- Update both the relevant script help text (`--help`) and the documentation when making changes
- Test changes on a real machine when possible (especially group/permission logic)

## Adding Support for a New Distribution

If you'd like to add support for another distro (Fedora, Rocky Linux, etc.):

1. Create a new folder under `scripts/` (e.g., `scripts/fedora/`)
2. Follow the same pattern as the existing `ubuntu/` and `omarchy/` folders
3. Add clear pre-flight detection for the new OS
4. Update the top-level README with the new support

## Pull Request Process

1. Fork the repository
2. Create a feature branch from `main`
3. Make your changes
4. Test the affected scripts
5. Submit a Pull Request with a clear description

We appreciate clean, well-documented contributions!

## Questions?

Open an issue with the `question` label. We're happy to help.
