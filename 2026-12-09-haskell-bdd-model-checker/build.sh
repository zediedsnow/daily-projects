#!/bin/sh
# Build warden and its test programs with plain GHC (no Cabal packages needed).
set -e
cd "$(dirname "$0")"
mkdir -p build
ghc -O2 -isrc -outputdir build/main -o warden app/Main.hs "$@"
ghc -O2 -isrc -outputdir build/fuzz -o fuzz test/Fuzz.hs "$@"
