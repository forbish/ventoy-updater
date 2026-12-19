# Contributing to Ventoy Updater

Start with a focused change against `main`. Explain what failed, the expected result and how you verified it. Include a regression test for a bug fix. Follow [SECURITY.md](SECURITY.md) for sensitive reports.

## Linux test matrix

On Debian or Ubuntu, install the test dependencies and run the same checks as [Shell CI](.github/workflows/ci-shell.yml).

```sh
sudo apt-get install bash busybox curl dash jq python3-yaml qemu-utils shellcheck zsh zstd
sh tests/run.sh
```

Use an ordinary user with writable `/run/lock`, `/var/tmp` and `/dev/shm`. Scratch and simulated media must be on different filesystems. The hosted Ubuntu runner installs packages before testing. The regression suite itself is offline and uses small fixtures. It fakes device discovery, download transport and selected failure conditions. It performs real file operations, digest checks and a small QCOW2 conversion.

For transfer changes, exercise progress, stalls, a full bad digest, USB readback failure, recovery and final logging. Include a portable non-root run. The fixtures use small local files and keep network requests out of CI.

The runner checks shell syntax, runs ShellCheck and launches the same updater scenarios under every required interpreter. A failed interpreter fails the job. The optional posh run is added when installed. Reproduce one case with `TEST_SHELL=bash-posix sh tests/regression.sh`.

| `TEST_SHELL` | Updater interpreter |
| --- | --- |
| unset | The executable’s `/bin/sh` shebang |
| `dash` | Dash |
| `bash`, `bash-posix` | Bash with default options or `--posix` |
| `busybox-ash` | `busybox ash` without requiring an `ash` symlink |
| `zsh-sh`, `zsh` | `zsh --emulate sh` or a native zsh launch, both without user startup files |
| `posh` | The optional Debian posh shell |

The harness stays in `sh`. The selected interpreter runs the updater itself for each invocation. For a distribution check on Alpine, install `coreutils curl diffutils findutils gawk grep jq py3-yaml qemu-img sed util-linux util-linux-misc zstd`. Use `TEST_SHELL=ash sh tests/regression.sh` as an unprivileged user with the same filesystem requirements. Allow more than 512 MiB free in `/dev/shm`. Small container defaults may need `--shm-size=1g`.

## PowerShell

[Windows CI](.github/workflows/ci-windows.yml) validates the public example and exercises the Windows implementation on a native runner. Shell CI also runs the offline PowerShell tests if `pwsh` is present. Use PowerShell 7.3 or newer with PyYAML available to the isolated Python interpreter (`python -I` on Windows or `python3 -I` on Linux).

```powershell
pwsh -NoProfile -File tests/windows.ps1
```

These tests substitute Windows storage discovery. They exercise the real temporary filesystem, including long filenames, lock replay, interrupted copies and rollback. Never pass a physical drive to a CI test.

## Disk and boot checks

For changes to filesystem handling or scheduling, inspect [tests/exfat.sh](tests/exfat.sh) and run `sudo sh tests/exfat.sh` on a disposable systemd Linux host. It needs exfatprogs, fdisk, udev, loop devices, private mount namespaces and journald. It creates a sparse 640 MiB GPT disk, isolates `/etc/cron.d` and invokes the generated command directly. It checks journal delivery without waiting for the weekly schedule. Keep this privileged test out of pull request jobs.

For raw disk changes, use a disposable VM with a virtual USB disk and no physical storage attached. Test setup and upgrade with udev running. Verify that an existing exclusive disk lock blocks erasure and bootloader updates before unmounting. After a successful upgrade check the data partition ID, image digest, enrollment certificate, Secure Boot support and strict policy.

Distinguish simulated results, filesystem integration and actual hardware tests. For bootloader changes, report the versions, partition layout, Secure Boot state and what actually launched. Redact identifiers, private manifests, lockfiles, media paths and signed download URLs.

## Design conventions

- Keep `ventoy-updater` executable and deployable beside `ventoy-manifest.py` and the unmodified `sh-helpers` release. Use POSIX syntax, snake_case functions and kebab-case flags. Describe each function’s purpose, outputs and side effects.
- Register switches with `arg_bool`, validate combinations in `validate_options`, document them in `help_doc` and test both CLI layouts. Preserve explicit erase authorization and disk identity checks.
- Use subshells for private work and reserve shared variables for explicit outputs. Avoid shell-specific special names such as `path`, `status` and `options`. Check failure paths as well as successful copies.
- Preserve manifest and lock compatibility or document the migration. Keep provider discovery separate from disk writes. Add success and failure fixtures for both hosts when changing shared behavior. Verify that a missing or mismatched checksum cannot replace the destination.

## Shared dependencies

[Contractor](.github/contractor.json5) records the upstream version or commit, source URL and SHA-256 for each vendored file. Use the `tools/sync-vendored.py` CLI from a trusted checkout of the revision pinned in [the drift workflow](.github/workflows/contractor-check.yml). Set `CONTRACTOR` to that script’s absolute path.

```sh
python3 "$CONTRACTOR" --root . --check
```

For an intentional change, update the appropriate version or commit in the manifest, refresh only that vendor and inspect the resulting diff.

```sh
python3 "$CONTRACTOR" --root . --id sh-helpers
sha256sum sh-helpers
python3 "$CONTRACTOR" --root . --check
sh tests/run.sh
```

- **sh-helpers**. Renovate tracks upstream GitHub releases. Compare the asset hash with the release digest and review the upstream licence. Include the asset, manifest and any required licence update together. Contribute library fixes upstream.
- **Shell CI**. This is an exact copy of `workflows/shell.yml` from the pinned `forbish/repo-template` library revision. Use `--id shell-ci` for authorized refreshes. Keep project checks in `tests/run.sh` and propose shared workflow edits upstream. Renovate excludes the vendored workflow from direct edits. Keep its automatic tracking disabled and never pass private source credentials to pull request jobs.
- **Contractor drift check**. Renovate can squash minor and patch action updates in `contractor-check.yml` after all required checks pass. The `ci-` branch prefix separates them from updates to the same action elsewhere. Remove this exception before granting the job secrets or write permissions. Major updates, other workflow changes and Contractor manifest changes require manual review.

Contributions are accepted under the [MIT licence](LICENSE).
