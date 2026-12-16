#!/bin/sh
# Installs eemeli/yaml (the second opinion for tests/fuzz.php and tests/minimize.php).
set -e
cd "$(dirname "$0")"
[ -f package.json ] || npm init -y >/dev/null
npm install --no-audit --no-fund yaml@2.9.1 >/dev/null
node make-te.js
