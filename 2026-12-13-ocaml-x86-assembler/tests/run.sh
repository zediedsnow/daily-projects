#!/bin/sh
# End-to-end tests for anvil. Run from the project directory: sh tests/run.sh
set -u
pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
T=$(mktemp -d)

echo "== demo programs (anvil -> static ELF -> run)"
build/mandel > $T/m.txt && cmp -s $T/m.txt tests/expected/mandel.txt && ok "mandel output" || bad "mandel output"
build/sieve > $T/s.txt && cmp -s $T/s.txt tests/expected/sieve.txt && ok "sieve output" || bad "sieve output"
build/bf examples/hello.bf > $T/h.txt && cmp -s $T/h.txt tests/expected/hello.txt && ok "bf hello.bf" || bad "bf hello.bf"
[ "$(printf 'round trip\n' | build/bf examples/cat.bf)" = "round trip" ] && ok "bf cat.bf (stdin)" || bad "bf cat.bf (stdin)"
build/bf /nonexistent 2>/dev/null; [ $? -eq 1 ] && ok "bf error exit" || bad "bf error exit"

if command -v as >/dev/null && command -v ld >/dev/null && command -v objdump >/dev/null; then
  echo "== examples: anvil -c objects identical to GNU as, and link with ld"
  for e in mandel sieve bf; do
    ./anvil -c examples/$e.s -o $T/$e.a.o && as examples/$e.s -o $T/$e.g.o || { bad "$e assemble"; continue; }
    same=1
    for s in .text .data .rodata; do
      objcopy -O binary -j $s $T/$e.a.o $T/1 2>/dev/null; objcopy -O binary -j $s $T/$e.g.o $T/2 2>/dev/null
      cmp -s $T/1 $T/2 || same=0
    done
    readelf -rW $T/$e.a.o | awk 'NF>=7 && $1 ~ /^0/ {print $1,$3,$5,$6,$7}' | sort > $T/r1
    readelf -rW $T/$e.g.o | awk 'NF>=7 && $1 ~ /^0/ {print $1,$3,$5,$6,$7}' | sort > $T/r2
    cmp -s $T/r1 $T/r2 || same=0
    [ $same = 1 ] && ok "$e.o == gas (sections + relocations)" || bad "$e.o == gas"
    ld -o $T/$e.ld $T/$e.a.o && ok "$e.o links with ld" || bad "$e.o links with ld"
  done
  $T/mandel.ld | cmp -s - tests/expected/mandel.txt && ok "ld-linked mandel runs" || bad "ld-linked mandel runs"

  echo "== disassembler output identical to objdump -d -M intel"
  for f in build/mandel build/sieve build/bf $T/bf.ld $T/sieve.g.o; do
    ./anvil -d $f | sed 's/[ \t]*$//' | grep -v '^$' > $T/d1
    objdump -d -M intel $f | sed -n '/^Disassembly/,$p' | sed 's/[ \t]*$//' | grep -v '^$' > $T/d2
    cmp -s $T/d1 $T/d2 && ok "disasm $(basename $f)" || bad "disasm $(basename $f)"
  done

  echo "== differential fuzzing against GNU as / objdump (quick run)"
  ./fuzz insn 20 7 | tail -1 | grep -q " 0 failing" && ok "10,000 random instructions" || bad "random instructions"
  ./fuzz prog 200 7 | tail -1 | grep -q "200/200" && ok "200 random programs" || bad "random programs"
  ./fuzz dis 30 7 | tail -1 | grep -q " 0 differing" && ok "disassembly of 30 files" || bad "disassembly fuzz"
else
  echo "(binutils not found: skipping comparisons against GNU as/objdump)"
fi

rm -rf $T
echo "== $pass passed, $fail failed"
[ $fail -eq 0 ]
