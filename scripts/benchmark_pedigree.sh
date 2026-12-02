#!/usr/bin/env bash
# Usage: bash scripts/benchmark_pedigree.sh output/prefix scripts/benchmark_NAME.R [oracle]
# The prefix receives the R output (.log) and elapsed time / summed tree RSS (.csv).
set -euo pipefail
prefix=$1
shift
mkdir -p "$(dirname "$prefix")"
start=$(date +%s.%N)
Rscript --vanilla "$@" > "$prefix.log" &
pid=$!
peak=0
while kill -0 "$pid" 2>/dev/null; do
  rss=$(ps -e -o pid=,ppid=,rss= | awk -v root="$pid" '
    { parent[$1] = $2; mem[$1] = $3 }
    END {
      for (p in parent) {
        q = p
        while (q && q != 1 && q != root) q = parent[q]
        if (q == root) total += mem[p]
      }
      print total + 0
    }')
  if (( rss > peak )); then peak=$rss; fi
  sleep 0.2
done
wait "$pid"
end=$(date +%s.%N)
awk -v start="$start" -v end="$end" -v peak="$peak" 'BEGIN {
  print "wall_s,peak_tree_rss_mb"
  printf "%.2f,%.2f\n", end-start, peak/1024
}' > "$prefix.csv"
