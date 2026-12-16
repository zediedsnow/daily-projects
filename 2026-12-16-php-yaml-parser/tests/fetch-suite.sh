#!/bin/sh
# Fetches the official yaml-test-suite data (release data-2022-01-17, the latest) into tests/yaml-test-suite.
set -e
cd "$(dirname "$0")"
[ -d yaml-test-suite ] || git -c advice.detachedHead=false clone --quiet --depth 1 --branch data-2022-01-17 https://github.com/yaml/yaml-test-suite.git yaml-test-suite
echo "yaml-test-suite ready: $(ls yaml-test-suite | wc -l) entries"
