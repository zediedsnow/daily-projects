#!/usr/bin/env bash
# Downloads the external test suites into ./testdata (git-ignored):
#   * Tom Harte's SingleStepTests for the NMOS 6502 (256 x 10,000 cases, ~800 MB)
#   * Klaus Dormann's 6502 functional test binary
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p testdata/6502
base=https://raw.githubusercontent.com/SingleStepTests/65x02/main/6502/v1
printf '%02x\n' $(seq 0 255) | xargs -P 16 -I{} sh -c \
  "[ -s testdata/6502/{}.json ] || curl -sfL --compressed -o testdata/6502/{}.json $base/{}.json"
curl -sfL -o testdata/6502_functional_test.bin \
  https://raw.githubusercontent.com/Klaus2m5/6502_65C02_functional_tests/master/bin_files/6502_functional_test.bin
echo "fetched $(ls testdata/6502 | wc -l) SingleStepTests files + Klaus functional test"
