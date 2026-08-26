#!/bin/bash
# Печатает список SPM-пакетов, в которых есть изменения.
# По умолчанию сравнивает рабочее дерево с HEAD; можно передать иную базу:
#   ./scripts/affected-packages.sh main
set -uo pipefail
cd "$(dirname "$0")/.."

BASE="${1:-}"

if [ -n "$BASE" ]; then
  CHANGED=$( { git diff --name-only "$BASE"...HEAD; git diff --name-only; } 2>/dev/null )
elif git rev-parse --verify --quiet HEAD >/dev/null; then
  CHANGED=$( { git diff --name-only HEAD
               git diff --name-only --cached
               git ls-files --others --exclude-standard; } 2>/dev/null )
else
  # в репозитории ещё нет коммитов — всё, что есть, считается изменённым
  CHANGED=$( { git ls-files --cached --others --exclude-standard; } 2>/dev/null )
fi

echo "$CHANGED" \
  | grep '^Packages/' \
  | cut -d/ -f2 \
  | sort -u \
  | while read -r pkg; do
      [ -n "$pkg" ] && [ -d "Packages/$pkg" ] && echo "$pkg"
    done
