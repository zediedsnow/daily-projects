#!/usr/bin/env bash
# Benchmark birch against the system bzip2 on one input file (default: a tar
# of /usr/share/doc and /usr/include).  Each timing is the best of 3 runs.
set -euo pipefail
cd "$(dirname "$0")/.."
IN=${1:-}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
if [ -z "$IN" ]; then
    IN=$TMP/corpus.tar
    tar cf "$IN" /usr/share/doc /usr/include 2>/dev/null || true
fi
SIZE=$(stat -c%s "$IN")
best() {  # best wall time of 3 runs of "$@" (stdout to $OUT)
    local b=999999
    for _ in 1 2 3; do
        local s=$(date +%s%N); "$@" > "$OUT"; local e=$(date +%s%N)
        local t=$(( (e - s) / 1000000 )); (( t < b )) && b=$t
    done
    echo "$b"
}
row() { printf "  %-28s %8.2f s  %7.1f MB/s  %s\n" "$1" "$(echo "$2/1000" | bc -l)" "$(echo "$SIZE/1000/$2" | bc -l)" "$3"; }
echo "input: $IN ($SIZE bytes), $(nproc) cores"
echo "compress:"
OUT=$TMP/ref.bz2;   t=$(best bzip2 -9 -c "$IN");            row "bzip2 -9"          "$t" "$(stat -c%s $OUT) bytes"
OUT=$TMP/b1.bz2;    t=$(best ./birch -9 -p1 -c "$IN");      row "birch -9 -p1"      "$t" "$(stat -c%s $OUT) bytes, $(cmp -s $OUT $TMP/ref.bz2 && echo identical || echo DIFFERENT)"
OUT=$TMP/b2.bz2;    t=$(best ./birch -9 -p$(nproc) -c "$IN"); row "birch -9 -p$(nproc)" "$t" "$(stat -c%s $OUT) bytes, $(cmp -s $OUT $TMP/ref.bz2 && echo identical || echo DIFFERENT)"
OUT=$TMP/u.bz2;     t=$(best ./birch -9 -u -p$(nproc) -c "$IN"); row "birch --ultra -p$(nproc)" "$t" "$(stat -c%s $OUT) bytes ($(echo "scale=2; 100*($(stat -c%s $TMP/ref.bz2)-$(stat -c%s $OUT))/$(stat -c%s $TMP/ref.bz2)" | bc)% smaller)"
echo "decompress (bzip2's file):"
OUT=$TMP/d0; t=$(best bzip2 -dc $TMP/ref.bz2);              row "bzip2 -d" "$t" ""
OUT=$TMP/d1; t=$(best ./birch -dc -p1 $TMP/ref.bz2);        row "birch -d -p1" "$t" "$(cmp -s $TMP/d1 "$IN" && echo correct || echo WRONG)"
OUT=$TMP/d2; t=$(best ./birch -dc -p$(nproc) $TMP/ref.bz2); row "birch -d -p$(nproc)" "$t" "$(cmp -s $TMP/d2 "$IN" && echo correct || echo WRONG)"
