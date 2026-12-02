#!/usr/bin/env bash
# Build vellum with plain swiftc (no package manager needed).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -O -wmo Sources/vellum/*.swift -o .build/vellum
echo "built .build/vellum"
