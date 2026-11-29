#!/usr/bin/env bash
# Compare command-line behaviour (flags, I/O modes, exit codes) of sift and jq.
here=$(cd "$(dirname "$0")" && pwd); sift=$here/../sift
pass=0 fail=0
check() {   # input args...
  local input=$1; shift
  local want got
  want=$(printf '%s' "$input" | jq "$@" 2>/dev/null; echo "exit=$?")
  got=$(printf '%s' "$input" | "$sift" "$@" 2>/dev/null; echo "exit=$?")
  if [[ $want == "$got" ]]; then ((pass++)); else ((fail++)); printf 'FAIL: %s\n  jq:   %q\n  sift: %q\n' "$*" "$want" "$got"; fi
}
J='{"b":[1,"x",{"c":null}],"a":"é\u0001","n":1.50}'
check "$J" .
check "$J" -c .
check "$J" -S .
check "$J" --tab .
check "$J" --indent 1 .
check "$J" --indent 0 .
check "$J" -r '.a, .b[1]'
check "$J" -j '.b[]'
check "$J" -a .
check "$J" -ac .
check "$J" -cS .
check '1 2 3' -s .
check '1 2 3' -c -s 'map(. * 2)'
check $'a\nb\n\nc' -R .
check $'a\nb\nc' -Rs .
check $'a\nb' -Rr 'ascii_upcase'
check '' -n '1, 2'
check '' -n --arg x 'hi there' '$x'
check '' -n --argjson x '{"k":[1,2]}' '$x.k[1]'
check '' -nc --arg a 1 --argjson b 2 '$ARGS'
check '' -nc '$ARGS' --args a b c
check '' -nc '$ARGS.positional' --jsonargs 1 '{"x":2}' null
check '1 2 3' -n '[inputs]'
check '1 2 3' -n 'input, input'
check '1 2 3' -c '[., input]'
check 'true' -e .
check 'false' -e .
check 'null' -e .
check '1' -e empty
check '{"a":1}' '.a.b'
check '[1,2]' '.[] | error("boom")'
check '1' 'nosuchfunction'
check '1' '.['
check '{"a":' .
check '[1,[2,[3]]]' -c 'getpath(["x"])?, paths, leaf_paths?'
check '"x"' -r '@base64, @uri, @html, @sh, @json'
check '[1,"a,b",null]' -r '@csv, @tsv'
check '{"t":1700000000}' -r '.t | todate, (todate | fromdate), (gmtime | mktime), strftime("%A %d %B %Y")'
check '"2015-03-05T23:51:47Z"' 'fromdateiso8601'
check '' -n -r '"a\tb" | @text'
check '[3,1,2]' -c 'sort, (sort_by(-.)), (map(tostring) | join("-"))'
check '{"user":"alice","roles":["admin","dev"]}' -r '"\(.user) has \(.roles | length) roles: \(.roles | join(", "))"'
check '' -n 'halt_error("custom\n")'
check '' -n '{"a":1} | halt_error(3)'
check '' -n '"bye" | halt'
check '[1,2,3]' -c '.[1:] as [$a, $b] | {$a, $b}'
check '' -nc '[limit(5; repeat(1; . * 2))]?, ([range(10)] | [.[] | select(. % 3 == 0)])'
printf '%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
