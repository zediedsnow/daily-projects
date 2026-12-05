#!/usr/bin/env bash
# Mutation check: plant five realistic allocator bugs, one at a time, and make
# sure the stress test notices every one of them.
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
caught=0; total=0
mut() {
  total=$((total+1))
  sed "$1" mallard.c > "$T/m.c"
  cmp -s mallard.c "$T/m.c" && { echo "mutation did not apply: $2"; return; }
  gcc -O2 -w -o "$T/st" tests/stress.c "$T/m.c" -lpthread
  if ( timeout 120 "$T/st" 1 200000 1 > "$T/out" 2>&1 ) 2>/dev/null; then r="MISSED"; else r="caught"; caught=$((caught+1)); fi
  printf "%-28s %s: %s\n" "$2" "$r" "$(grep -m1 -E 'FAIL|mallard|invariant-errors=[1-9]' "$T/out" | cut -c1-70)"
}
mut 's|return n ? (unsigned)((n - 1) >> 4) : 0;|return n ? (unsigned)((n - 1) >> 4) - (n > 100) : 0;|' "size class one too small"
mut 's|h->used--;|if (h->used > 1) h->used--;|' "live count not decremented"
mut 's|if (i + n < NSPANS \&\& s->spans\[i + n\].state == SP_FREE) {|if (i + n < NSPANS \&\& s->spans[i + n].state != SP_HEADER) {|' "coalesces into a live run"
mut 's|size_t pw = m <= 16 ? 16|size_t pw = m <= 16 ? 32|; s|(size_t)1 << (64 - __builtin_clzl(m - 1));|(size_t)3 << (63 - __builtin_clzl(m - 1));|' "memalign picks odd class"
mut 's|memcpy(q, p, n < old ? n : old);|memcpy(q, p, (n < old ? n : old) / 2);|' "realloc copies half"
echo "$caught/$total mutants caught"
[ "$caught" -eq "$total" ]
