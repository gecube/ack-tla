#!/usr/bin/env bash
# TLC on AckReferences.tla: every cfg/ref/*.cfg, one line each.
# A reach-* config passes only if TLC reaches both of its states
# (it must report a violated NotReached* invariant).
cd "$(dirname "$0")"
for c in cfg/ref/*.cfg; do
  n=$(basename "$c" .cfg)
  out=$(MODULE=AckReferences ./run.sh "$c" 2>&1)
  v=$(printf '%s\n' "$out" | grep -oE '(Invariant|Temporal properties?) [A-Za-z]* ?(is|were) violated|Error: [A-Za-z ]*' | head -1)
  s=$(printf '%s\n' "$out" | grep -oE '[0-9]+ distinct states found' | head -1)
  printf '%-28s %-50s %s\n' "$n" "${v:-no violation}" "$s"
done
