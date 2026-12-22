#!/usr/bin/env bash
set -euo pipefail
: "${KERNEL_SRC:?}" "${REPO_ROOT:?}"
cd "$KERNEL_SRC"
for line in 'VERSION = 6' 'PATCHLEVEL = 6' 'SUBLEVEL = 165'; do
    grep -Fxq "$line" Makefile || { echo "Expected ACK 6.6.165" >&2; exit 1; }
done
for patch_file in "$REPO_ROOT/bore/memcomp-6.6-hooks.patch" \
                  "$REPO_ROOT/bore/memcomp-6.6-fixes.patch"; do
    sha256sum "$patch_file"
    git apply --check --whitespace=error "$patch_file"
    git apply --whitespace=error "$patch_file"
done
