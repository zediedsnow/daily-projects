#!/usr/bin/env bash
# For each grammar: emit a standalone parser with `lathe gen`, compile it with a harness, and
# check that it produces exactly the same reduction traces as lathe's own driver on random
# sentences (half of them mutated, so error positions are compared too).
set -euo pipefail
cd "$(dirname "$0")/.."
N=${N:-400}
W=$(mktemp -d)
for y in "$@"; do
  java -jar lathe.jar sentences "$y" "$N" 7 > "$W/s.txt"
  java -Xss1g -jar lathe.jar gen "$y" -o "$W/GeneratedParser.scala" >/dev/null
  rm -rf "$W/cls" && mkdir -p "$W/cls"
  scalac -d "$W/cls" "$W/GeneratedParser.scala" tests/GenHarness.scala
  SCALA_HOME=$(cd "$(dirname "$(readlink -f "$(command -v scalac)")")/.." && pwd)
  CP="$W/cls:$(find "$SCALA_HOME" -name 'scala3-library_3-*.jar' | grep -v sources | head -1):$(find "$SCALA_HOME" -name 'scala-library-2*.jar' | grep -v sources | head -1)"
  java -cp "$CP" GenHarness < "$W/s.txt" > "$W/gen.txt"
  # lathe's own traces
  awk -v y="$y" -v w="$W" 'BEGIN{print y, w"/dump.txt", w"/s.txt", w"/lathe.txt" > w"/batch.txt"}'
  java -Xss1g -jar lathe.jar batch "$W/batch.txt"
  total=$(wc -l < "$W/s.txt"); acc=$(grep -c ACC "$W/lathe.txt" || true)
  size=$(wc -c < "$W/GeneratedParser.scala")
  if cmp -s "$W/gen.txt" "$W/lathe.txt"; then
    echo "$(basename "$y"): generated parser ($size bytes) matches lathe on $total/$total sentences ($acc accepted)"
  else
    echo "$(basename "$y"): MISMATCH"; diff "$W/gen.txt" "$W/lathe.txt" | head; exit 1
  fi
done
rm -rf "$W"
