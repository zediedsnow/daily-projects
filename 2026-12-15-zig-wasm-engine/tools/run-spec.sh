#!/bin/sh
# Fetch the official WebAssembly 2.0 core test suite (spec repo, tag wg-2.0),
# lower every .wast script with tools/wast.py and run it through tide.
#   needs: git, python3 with `pip install wasmtime`
#   and, for names.wast only: (cd tools && npm i wabt)  -- see README
set -e
export WABT_JS=${WABT_JS:-$(cd "$(dirname "$0")" && pwd)/w2b.js}
cd "$(dirname "$0")/.."
WORK=${WORK:-/tmp/tide-spec}
[ -d "$WORK/spec" ] || git clone -q --depth 1 --branch wg-2.0 https://github.com/WebAssembly/spec.git "$WORK/spec"
rm -rf "$WORK/out" && mkdir -p "$WORK/out"
python3 tools/wast.py "$WORK/out" "$WORK"/spec/test/core/*.wast > "$WORK/lower.log"
./zig-out/bin/tide spec "$WORK"/out/*/*.jsonl
