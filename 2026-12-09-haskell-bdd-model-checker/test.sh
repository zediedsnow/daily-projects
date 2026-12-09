#!/bin/sh
# Build, model-check every example against the explicit-state oracle, then fuzz.
set -e
cd "$(dirname "$0")"
./build.sh
for m in models/*.wd; do
  ./warden --verify "$m" > /dev/null || { echo "oracle disagreement in $m"; exit 1; }
  ./warden --verify --no-fair "$m" > /dev/null || { echo "oracle disagreement in $m (no fairness)"; exit 1; }
  echo "ok  $m (symbolic and explicit agree, traces replay)"
done
./fuzz "${1:-3000}" "${2:-1}"
