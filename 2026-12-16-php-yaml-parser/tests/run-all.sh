#!/bin/sh
# Everything except the oracle comparison (which needs Node): ~1 minute.
set -e
cd "$(dirname "$0")/.."
sh tests/fetch-suite.sh
php tests/suite.php
php tests/fuzz.php 10000
php tests/roundtrip.php 20000 tests/yaml-test-suite
php tests/mutate.php tests/yaml-test-suite 20000
