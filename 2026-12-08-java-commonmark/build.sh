#!/usr/bin/env bash
# Builds quire.jar with nothing but a JDK (17+).
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build && mkdir -p build
javac --release 17 -Xlint:all -d build src/quire/*.java
cp src/quire/entities.txt build/quire/
jar --create --file quire.jar --main-class quire.Main -C build .
echo "built quire.jar"
