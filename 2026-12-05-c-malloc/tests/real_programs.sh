#!/usr/bin/env bash
# Run real programs with and without mallard (LD_PRELOAD) and require
# byte-identical output.  Each run also asks mallard to report itself, to
# prove it really was the allocator.
set -u
cd "$(dirname "$0")/.."
LIB="$PWD/libmallard.so"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 -c "
import random; r = random.Random(1)
with open('$TMP/lines.txt','w') as f:
    for i in range(1_000_000): f.write('%08x %s\n' % (r.getrandbits(32), 'x' * r.randrange(40)))"

declare -a NAMES CMDS
add() { NAMES+=("$1"); CMDS+=("$2"); }
add "python3 (PYTHONMALLOC=malloc)" "PYTHONMALLOC=malloc python3 tests/workload.py"
add "gcc -O2 (cc1 output)"          "gcc -O2 -c mallard.c -o $TMP/m.o && sha256sum < $TMP/m.o"
add "clang -O2 (LLVM output)"       "clang -O2 -c tests/stress.c -o $TMP/s.o && sha256sum < $TMP/s.o"
add "git log -p over this repo"     "git -C .. log -p --stat --format=%H%n%s | sha256sum"
add "git cat-file every object"     "git -C .. rev-list --objects --all | cut -d' ' -f1 | git -C .. cat-file --batch | sha256sum"
add "sort 1M lines, 2 threads"      "sort --parallel=2 -S 64M $TMP/lines.txt | sha256sum"
add "perl hashes + regex"           "perl -e 'my %h; for my \$i (1..400000) { my \$k = join q(-), (\$i*7919) % 100003, \$i % 97; push @{\$h{\$k % 5000}}, \$k; } my \$s = 0; for (sort keys %h) { \$s += scalar(@{\$h{\$_}}) * length(\$_); my \$j = join q(,), @{\$h{\$_}}; \$s += () = \$j =~ /\d{3}/g } print \"\$s\n\"'"
add "ruby objects + GC"             "ruby -rdigest -e 'h = Hash.new { |x, k| x[k] = [] }; 300_000.times { |i| h[i % 4999] << (i.to_s * (i % 5)) }; GC.start; puts Digest::SHA256.hexdigest(h.values.map(&:join).join)'"
add "node (V8 + libuv)"             "node -e 'let a=[];for(let i=0;i<300000;i++){a.push(JSON.stringify({i,s:\"x\".repeat(i%50)}))}; const crypto=require(\"crypto\");console.log(crypto.createHash(\"sha256\").update(a.sort().join()).digest(\"hex\"))'"
add "bash: 300 forks + pipes"       "for i in \$(seq 300); do echo \$i | sha256sum; done | sha256sum"
add "tar + gzip this repo"          "tar -C .. --sort=name --mtime=@0 --owner=0 --group=0 -cf - --exclude=.git . | gzip -9n | sha256sum"

pass=0; fail=0
TIMEFORMAT=%R
printf "%-34s %9s %9s  %s\n" "program" "glibc s" "mallard s" "result"
for i in "${!NAMES[@]}"; do
  c=${CMDS[$i]}
  # best of 3, interleaved, after one warm-up run of each
  bash -c "$c" > /dev/null 2>&1; LD_PRELOAD="$LIB" bash -c "$c" > /dev/null 2>&1
  t1=9999; t2=9999
  for rep in 1 2 3; do
    a=$( { time bash -c "$c" > "$TMP/a" 2>/dev/null; } 2>&1 )
    b=$( { time env LD_PRELOAD="$LIB" bash -c "$c" > "$TMP/b" 2>/dev/null; } 2>&1 )
    t1=$(python3 -c "print(min($t1, $a))"); t2=$(python3 -c "print(min($t2, $b))")
  done
  # prove mallard is really in charge: its exit report must appear
  used=$(LD_PRELOAD="$LIB" MALLARD_STATS=1 bash -c "$c" 2>&1 >/dev/null | grep -c "^mallard: segments")
  if cmp -s "$TMP/a" "$TMP/b" && [ -s "$TMP/a" ] && [ "$used" -gt 0 ]; then
    r="identical output  (mallard reports from $used processes)"; pass=$((pass+1))
  else
    r="MISMATCH (used=$used)"; fail=$((fail+1)); diff "$TMP/a" "$TMP/b" | head -5
  fi
  printf "%-34s %9s %9s  %s\n" "${NAMES[$i]}" "$t1" "$t2" "$r"
done
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
