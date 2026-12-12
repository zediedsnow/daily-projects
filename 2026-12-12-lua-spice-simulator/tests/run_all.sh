#!/usr/bin/env bash
# Runs every check. Needs lua5.4; the ngspice comparisons need ngspice on PATH.
set -e
cd "$(dirname "$0")/.."
lua5.4 tests/jacobian.lua 2000
if command -v ngspice >/dev/null; then
  lua5.4 tests/tran.lua
  lua5.4 tests/fuzz.lua 200 1 linear
  lua5.4 tests/fuzz.lua 200 2 nonlinear
else
  echo "ngspice not found: skipping differential tests"
fi
