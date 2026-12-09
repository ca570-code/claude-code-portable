# Repository Guidelines

## Layout

- `src/install.ps1`: installer and uninstaller. Every step must check current state first so the script is safe to re-run.
- `src/claude-launcher.ps1` and `src/claude-safe.cmd`: launcher with fail-back resolution.
- `tests/run-tests.ps1`: the full test suite, with no dependencies.

Document any new top-level directory in `README.md`.

## Commands

- Test: `pwsh -NoProfile -File tests\run-tests.ps1`
- Install locally: `pwsh -NoProfile -File src\install.ps1`

## Rules

- Scripts must run on both PowerShell 7 and Windows PowerShell 5.1. The test suite runs both.
- Never delete recursively in install or uninstall code. Remove only files the installer created.
- Never touch the user's real Claude Code install (`~\.local\bin`, `~\.local\share\claude`). Only read it and link to it.
- Tests use sandboxes with `cmd.exe` stand-ins and must not depend on a real Claude install.
- Add a test with each behavior change. Use 4-space indentation and CRLF line endings (see `.gitattributes`).
- Commits: concise imperative subjects, for example `Add version fallback`.
