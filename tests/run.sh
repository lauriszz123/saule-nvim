#!/bin/sh
# Runs every suite. From anywhere:
#
#   tests/run.sh
#
# Needs `nvim` on PATH. The suites are independent; all of them run, and the
# exit status says whether every one passed.
cd "$(dirname "$0")/.." || exit 1
status=0
for spec in indent syntax style toolchain; do
  printf '== %s\n' "$spec"
  nvim --headless -u NONE -l "tests/${spec}_spec.lua" || status=1
done
exit $status
