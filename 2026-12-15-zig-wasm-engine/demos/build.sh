#!/bin/sh
# Compile the demos to freestanding wasm32 (WASI imports only, no libc).
set -e
cd "$(dirname "$0")"
for f in *.c; do
  clang --target=wasm32 -O2 -nostdlib -mbulk-memory -msign-ext -mnontrapping-fptoint \
    -Wl,--export=_start -Wl,-z,stack-size=1048576 -o "${f%.c}.wasm" "$f"
done
ls -l *.wasm
