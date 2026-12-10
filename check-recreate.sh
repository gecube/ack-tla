#!/usr/bin/env bash
# TLC on AckRecreate.tla: every cfg/recreate/*.cfg, one line each.
# reach-* must report NotReachedNew violated (the new resource is reachable).
cd "$(dirname "$0")"
for c in cfg/recreate/*.cfg; do
  n=$(basename "$c" .cfg)
  out=$(MODULE=AckRecreate ./run.sh "$c" 2>&1)
  v=$(printf '%s\n' "$out" | grep -oE '(Invariant|Temporal properties?) [A-Za-z]* ?(is|were) violated|Error: [A-Za-z ]*' | head -1)
  printf '%-34s %s\n' "$n" "${v:-no violation}"
done
