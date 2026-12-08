#!/usr/bin/env bash
# Full verification: spec suite, adversarial-input scaling, and (if Node is available) the differential fuzzer.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
echo "== CommonMark 0.31.2 spec =="
java -jar quire.jar --spec spec/spec.txt
echo "== pathological inputs =="
java -jar quire.jar --pathological
if command -v node >/dev/null; then
  echo "== differential fuzzing vs commonmark.js and markdown-it =="
  (cd fuzz && npm install --silent && node differential.mjs "${FUZZ_DOCS:-100000}" "${FUZZ_SEED:-1}")
fi
