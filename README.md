# claude-code-portable

Run [Claude Code](https://docs.claude.com/en/docs/claude-code) on Windows like your other per-user "portable" programs. It gets its own folder under `%LOCALAPPDATA%\Programs`, an entry on your PATH, a Windows Terminal profile and a Start Menu shortcut. A launcher falls back to another copy if the main one breaks.

> Unofficial community tooling. Not affiliated with or endorsed by Anthropic.

## What it sets up

| Item | Location |
|---|---|
| `claude.exe` symlink → native install | `%LOCALAPPDATA%\Programs\Claude\claude.exe` |
| Fail-back launcher | `%LOCALAPPDATA%\Programs\Claude\claude-launcher.ps1`, `claude-safe.cmd` |
| PATH entry | User `Path` |
| Windows Terminal profile "Claude Code" | `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\ClaudeCode\` |
| Start Menu shortcut "Claude Code" | `%APPDATA%\Microsoft\Windows\Start Menu\Programs\` |

The symlink points to the native install (`~\.local\bin\claude.exe`). Updates from Claude Code's built-in auto-updater apply to it without any extra step.

## Requirements

- Windows 10/11
- Claude Code native install: `irm https://claude.ai/install.ps1 | iex`
- PowerShell 7 (`pwsh`) recommended. Windows PowerShell 5.1 also works.
- Admin rights or Developer Mode, for the symlink only. If neither is on, the installer asks once through UAC.

## Install / uninstall

```powershell
pwsh -NoProfile -File src\install.ps1
pwsh -NoProfile -File src\install.ps1 -Uninstall
```

Options: `-InstallDir <path>`, `-NoShortcut`, `-NoTerminalProfile`, `-NoPath`.

The installer checks the current state before every step, so you can run it again safely. Uninstalling removes only what it created. It never deletes the real Claude Code install.

## The launcher

Typing `claude` runs the symlink directly. `claude-safe`, the Terminal profile and the Start Menu shortcut go through the launcher instead. It tries these in order and runs the first one that exists and is a valid Windows program:

1. `Programs\Claude\claude.exe` (the symlink)
2. `~\.local\bin\claude.exe`
3. The newest file in `~\.local\share\claude\versions\`
4. `~\.local\bin\claude.exe.old.*`, the previous version the updater leaves behind. Keep one as a fail-back.

```powershell
claude-safe -Check     # show which copy would run
claude-safe -Repair    # recreate a broken symlink (UAC prompt)
claude-safe --version  # any other arguments go to claude
```

Fallbacks and errors are printed and also written to `Programs\Claude\launcher.log`, which is rotated at 512 KB.

## Development

```
src/      installer and launcher
tests/    dependency-free test suite
```

Run all tests (no modules needed; runs under both `pwsh` and Windows PowerShell 5.1 when present):

```powershell
pwsh -NoProfile -File tests\run-tests.ps1
```

The tests use copies of `cmd.exe` as stand-ins for `claude.exe` inside throwaway sandboxes. They never touch your real install. CI runs the same command on `windows-latest`.

## License

[MIT](LICENSE)
