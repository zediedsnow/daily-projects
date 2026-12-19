#!/usr/bin/env bash
# Reproduce the Bison canonical-lr bug from examples/bison-canonical-bug.y
set -euo pipefail
cd "$(dirname "$0")/.."
W=$(mktemp -d)
for lr in canonical-lr ielr lalr; do
  { sed "s/^%define lr.type .*/%define lr.type $lr/" examples/bison-canonical-bug.y
    cat <<'C'
%%
#include <stdio.h>
static const char *in;
int yylex(void) { char c = *in++; return c == 'A' ? A : c == 'B' ? B : c == 'C' ? C : c == 'D' ? D : 0; }
void yyerror(const char *s) { (void)s; }
int main(int argc, char **argv) {
  for (int i = 1; i < argc; i++) { in = argv[i]; printf(" %s:%s", argv[i], yyparse() ? "REJECTED" : "accepted"); }
  puts("");
}
C
  } > "$W/g.y"
  sed -i 's/^%token A B C D$/%token A B C D\n%{\nint yylex(void); void yyerror(const char *);\n%}/' "$W/g.y"
  bison -Wno-other -o "$W/g.c" "$W/g.y" 2>/dev/null
  gcc -w -o "$W/g" "$W/g.c"
  printf 'bison %-13s' "$lr"; "$W/g" AD C AC AAC
done
for lr in canonical-lr lalr; do
  printf 'lathe %-13s' "$lr"
  for s in "A D" "C" "A C" "A A C"; do
    # shellcheck disable=SC2086
    r=$(java -jar lathe.jar trace examples/bison-canonical-bug.y --lr=$lr $s 2>/dev/null)
    case $r in *ACC) v=accepted;; *) v=REJECTED;; esac
    printf ' %s:%s' "${s// /}" "$v"
  done
  echo
done
echo "bison's canonical-lr state for 'n: C .' after 'A':"
bison -Wno-other -r all -o "$W/r.c" examples/bison-canonical-bug.y 2>/dev/null
grep -E '^ +[0-9]+ n: C \.' "$W/r.output" | sed 's/^/   /'
rm -rf "$W"
