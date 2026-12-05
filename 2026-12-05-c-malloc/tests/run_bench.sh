#!/usr/bin/env bash
# Micro-benchmarks: glibc ptmalloc vs mallard (best of 3 runs each).
cd "$(dirname "$0")/.."
printf "%-8s %20s %20s\n" workload "glibc Mops/s (RSS)" "mallard Mops/s (RSS)"
for w in churn threads xthread strings large; do
  best() { for i in 1 2 3; do "$@" ./bench $w; done | sort -k2 -n -r | head -1; }
  g=$(best env); m=$(best env LD_PRELOAD=./libmallard.so)
  printf "%-8s %12s (%5s MiB) %12s (%5s MiB)\n" $w "$(echo $g | awk '{print $2}')" "$(echo $g | awk '{print $4}')" \
                                                   "$(echo $m | awk '{print $2}')" "$(echo $m | awk '{print $4}')"
done
