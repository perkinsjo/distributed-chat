#!/usr/bin/env bash
# Show row counts and a content hash per table on every node.
# Exits 0 if all nodes match, 1 if they differ.
#
#   ./scripts/compare.sh          print the comparison
#   ./scripts/compare.sh -q       no output, exit code only
#
# Hashes cover replicated columns only. changed_seq is excluded because it is
# node-local and is expected to differ.
set -uo pipefail
cd "$(dirname "$0")"
source ./lib.sh

SQL="SELECT
  (SELECT count(*) || '/' || left(md5(coalesce(string_agg(
      (id, name, created_by, created_at, origin_node)::text, '|' ORDER BY id), '')), 8)
   FROM rooms),
  (SELECT count(*) || '/' || left(md5(coalesce(string_agg(
      (id, room_id, sender, body, created_at, origin_node)::text, '|' ORDER BY id), '')), 8)
   FROM messages),
  (SELECT count(*) || '/' || left(md5(coalesce(string_agg(
      (room_id, user_id, subscribed, version, origin_node)::text, '|'
      ORDER BY room_id, user_id), '')), 8)
   FROM subscriptions);"

quiet=false; [ "${1:-}" = "-q" ] && quiet=true
$quiet || printf '%-6s %-16s %-16s %-16s\n' node rooms messages subscriptions

first=""; same=true
for n in $NODES; do
  row=$(q "$n" "$SQL" 2>/dev/null) || row="unreachable"
  $quiet || printf '%-6s %-16s %-16s %-16s\n' "$n" $(echo "$row" | tr '|' ' ')
  if [ -z "$first" ]; then first="$row"; elif [ "$row" != "$first" ]; then same=false; fi
done

if $same; then $quiet || echo "CONVERGED"; exit 0
else $quiet || echo "DIVERGED"; exit 1; fi
