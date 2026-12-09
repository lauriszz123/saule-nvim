#!/bin/sh
# Runs every suite. From anywhere:
#
#   tests/run.sh
#
# Needs `nvim` on PATH. The suites are independent; all of them run, and the
# exit status says whether every one passed. The editor suite also needs a
# `saule-lsp` (`SAULE_LSP_PATH`, `$PATH` or `~/.saule/bin`) and says it was
# skipped without one.
cd "$(dirname "$0")/.." || exit 1
status=0
for spec in indent syntax style toolchain editor; do
  printf '== %s\n' "$spec"
  nvim --headless -u NONE -l "tests/${spec}_spec.lua" || status=1
done
exit $status
