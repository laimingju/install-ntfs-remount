# Repository Guidelines

## Project Structure & Module Organization

This repository is intentionally small. `install-ntfs-remount.sh` is the only source file and contains the installer, diagnostics, runtime-script template, LaunchDaemon plist generation, and uninstall flow. Installation writes generated files to `/usr/local/sbin/ntfs-remount.sh` and `/Library/LaunchDaemons/com.local.ntfs-remount.plist`; these are runtime artifacts, not repository source. Logs are written to `/var/log/ntfs-remount.log`.

If the project grows, place shell tests under `tests/` and keep fixtures isolated from real disks and system LaunchDaemons.

## Build, Test, and Development Commands

There is no compilation step or dependency manifest. Run checks from the repository root:

- `bash -n install-ntfs-remount.sh` — validate Bash syntax without executing the installer.
- `shellcheck install-ntfs-remount.sh` — run static analysis when ShellCheck is installed.
- `sudo bash install-ntfs-remount.sh doctor` — report macOS, Homebrew, macFUSE, ntfs-3g, and daemon status.
- `sudo bash install-ntfs-remount.sh test` — dry-run the installed runtime scanner; installation must already exist.
- `sudo bash install-ntfs-remount.sh install` — install dependencies and system files. This changes the host and should only be used on a suitable macOS test machine.
- `sudo bash install-ntfs-remount.sh uninstall` — remove the daemon and runtime script while retaining dependencies.

## Coding Style & Naming Conventions

Target Bash and preserve `set -Eeuo pipefail`. Use two-space indentation, lowercase `snake_case` for functions and local variables, and uppercase `SCREAMING_SNAKE_CASE` for constants. Quote expansions, prefer `[[ ... ]]` for conditions, and use the existing `info`, `ok`, `warn`, and `die` helpers for user-facing output. Keep generated runtime code inside the quoted heredoc and remember that it executes independently after installation.

## Testing Guidelines

At minimum, run `bash -n` and ShellCheck after every change. For behavior changes, test `doctor` and the dry-run path on macOS before exercising a real NTFS volume. Never make automated tests unmount or rewrite disks by default. Verify both Intel (`/usr/local`) and Apple Silicon (`/opt/homebrew`) path handling when dependency discovery changes.

## Commit & Pull Request Guidelines

The repository has no existing commit history, so use concise imperative subjects such as `Fix NTFS mount detection`. Keep commits focused. Pull requests should explain the macOS versions and architecture tested, list validation commands, and call out changes to privileged paths, dependency installation, disk handling, or LaunchDaemon behavior. Include relevant redacted log excerpts for runtime fixes; screenshots are only needed for system-settings steps.
