#!/bin/sh
# Entry point for repo-template's Shell CI workflow and local Linux checks.
set -eu
cd "$(dirname "$0")/.."

if [ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then
    # Use Ubuntu's Python with its matching PyYAML package.
    sudo apt-get -qq update
    sudo apt-get -qq install -y --no-install-recommends busybox curl jq python3-yaml qemu-utils shellcheck zsh zstd
    export PATH="/usr/bin:$PATH"
fi

for tool in bash busybox dash zsh python3 curl jq qemu-img shellcheck zstd; do
    command -v "$tool" >/dev/null || { echo "Missing test dependency: $tool" >&2; exit 1; }
done
python3 -I -c 'import yaml'
python3 -I tests/macos.py
dash -n ventoy-updater
dash -n ventoy-provision
shellcheck -x -s sh ventoy-updater ventoy-provision
for script in tests/*.sh; do dash -n "$script"; done
shellcheck tests/*.sh
# Exercise the installed shebang and run the complete offline CLI suite in
# each interpreter. Keep a single hosted job and report every failed lane.
./ventoy-updater --version
set -- dash bash bash-posix busybox-ash zsh-sh zsh
if command -v posh >/dev/null; then set -- "$@" posh; fi
failed=''
for variant do
    printf '\nTesting %s\n' "$variant"
    if TEST_SHELL="$variant" sh tests/regression.sh; then
        printf 'PASS %s\n' "$variant"
    else
        printf 'FAIL %s\n' "$variant" >&2
        failed="$failed $variant"
    fi
done
if [ -n "$failed" ]; then
    printf 'Failed shells:%s\n' "$failed" >&2
    exit 1
fi

if command -v pwsh >/dev/null; then
    pwsh -NoProfile -File tests/windows.ps1
fi
