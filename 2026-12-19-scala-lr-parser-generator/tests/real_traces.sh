#!/usr/bin/env bash
# Parse random sentences of real grammars with Bison's generated C parser and with lathe's
# driver, and compare the complete reduction sequences and error positions.
#   usage: tests/real_traces.sh [--lr=canonical-lr] [--default=accepting] FILE.y...
set -euo pipefail
cd "$(dirname "$0")/.."
OPTS=(); FILES=()
for a in "$@"; do case $a in --*) OPTS+=("$a");; *) FILES+=("$a");; esac; done
N=${N:-2000}
for y in "${FILES[@]}"; do
  W=$(mktemp -d)
  java -Xmx6g -Xss1g -jar lathe.jar bisonize "$y" "$W" "$N" "${OPTS[@]}"
  bison -Wnone -o "$W/b.c" "$W/b.y"
  gcc -O1 -w -o "$W/b" "$W/b.c"
  "$W/b" < "$W/sent.txt" > "$W/bison.txt"
  total=$(wc -l < "$W/sent.txt"); acc=$(grep -c 'ACC$' "$W/bison.txt" || true)
  red=$(awk '{n += NF - ($NF == "ACC" ? 1 : 2)} END {print n}' "$W/bison.txt")
  if cmp -s "$W/bison.txt" "$W/lathe.txt"; then
    echo "$(basename "$y") ${OPTS[*]:-}: $total/$total traces identical to Bison's parser ($acc accepted, $red reductions)"
  else
    echo "$(basename "$y"): MISMATCH"; diff "$W/bison.txt" "$W/lathe.txt" | head -6; exit 1
  fi
  rm -rf "$W"
done
