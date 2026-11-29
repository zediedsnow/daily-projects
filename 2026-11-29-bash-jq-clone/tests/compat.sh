#!/usr/bin/env bash
# Differential test: run every case through real jq and through sift and
# compare stdout + exit status byte for byte.
#   case file format: one case per line, either
#       FILTER                      (run with -n)
#       INPUT<TAB>FILTER            (INPUT fed on stdin)
#   lines starting with '#' are comments.
# usage: tests/compat.sh [casefile...]   (default: tests/cases.txt)
here=$(cd "$(dirname "$0")" && pwd)
source "$here/../sift"
load_prelude
pass=0 fail=0
for file in "${@:-$here/cases.txt}"; do
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z $line || $line == '#'* ]] && continue
    if [[ $line == *$'\t'* ]]; then input=${line%%$'\t'*}; filter=${line#*$'\t'}; flags=(-c)
    else input=; filter=$line; flags=(-nc); fi
    want=$(jq "${flags[@]}" "$filter" <<< "$input" 2>/dev/null; echo "exit=$?")
    got=$( (main "${flags[@]}" "$filter" <<< "$input") 2>/dev/null; echo "exit=$?")
    if [[ $want == "$got" ]]; then ((pass++))
    else
      ((fail++))
      printf 'FAIL: %s\n  input: %s\n  jq:   %s\n  sift: %s\n' "$filter" "$input" "${want//$'\n'/ }" "${got//$'\n'/ }"
    fi
  done < "$file"
done
printf '%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
