# Security Policy

## Supported Versions

This project is a collection of deployment and validation scripts. Security updates will be applied to the latest version on the `main` branch.

| Version | Supported          |
| ------- | ------------------ |
| main    | ✅ Active support  |
| < 0.1.0 | ❌ No longer supported |

## Reporting a Vulnerability

If you discover a security vulnerability in these scripts (for example, unsafe handling of user input, privilege escalation risks during installation, or insecure defaults), please report it responsibly.

**Please do NOT open a public GitHub issue for security vulnerabilities.**

Instead, contact the maintainers privately by:

1. Opening a private security advisory on GitHub (recommended), or
2. Sending an email to the repository owner with the subject line: `[SECURITY] Vulnerability Report`

We will respond within a reasonable time and work with you to address the issue.

## Scope

This security policy applies to the scripts in this repository, particularly around:

- Installation logic that runs with elevated privileges (`sudo`)
- Handling of SSH keys or user groups
- Any network calls made during setup

Thank you for helping keep this project and its users safe.
