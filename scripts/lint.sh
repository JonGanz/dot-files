#!/usr/bin/env bash
# lint.sh - syntax-check every script in this repo, plus shellcheck if installed.
#
# Usage: ./setup lint [FILE...]
#   no args   lint setup, scripts/*.sh, dotfiles/bin/*, dotfiles/bashrc.d/*.sh
#   FILE...   lint only the given files
#
# Exits non-zero if any file fails. A missing shellcheck is not a failure.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

cd "$REPO_ROOT"

# Files to check: the arguments, or the default set.
if (($#)); then
  files=("$@")
else
  files=(setup scripts/*.sh)
  # Globs that match nothing stay literal, so only add real files. Skip
  # scripts in other languages (a shebang naming something but sh/bash).
  for f in dotfiles/bin/* dotfiles/bashrc.d/*.sh; do
    [[ -f $f ]] || continue
    [[ $(head -n1 "$f") =~ ^'#!'.*(python|perl|ruby|node) ]] && continue
    files+=("$f")
  done
fi

status=0

# Pass 1: bash -n catches syntax errors without running anything.
for f in "${files[@]}"; do
  if ! bash -n "$f"; then
    echo "syntax error: $f" >&2
    status=1
  fi
done

# Pass 2: shellcheck, when available. bashrc.d files are sourced, so they have
# no shebang (SC2148); SC1091 stops it chasing sourced files that may not exist.
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --shell=bash --external-sources --exclude=SC1091,SC2148 "${files[@]}" || status=1
else
  echo "shellcheck not installed; only bash -n ran" >&2
fi

((status)) || echo "lint ok (${#files[@]} files)"
exit "$status"
