#!/usr/bin/env bash
# Simulate network partitions on the local cluster.
#
#   ./scripts/partition.sh cut NODE     disconnect node NODE (database and worker)
#   ./scripts/partition.sh heal NODE    reconnect it
#   ./scripts/partition.sh demo NODE    full run: cut, write on both sides, heal,
#                                       and time how long the nodes take to converge
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh
NET="${NET:-chatnet}"

wait_converged() { # TIMEOUT_SECONDS; prints elapsed seconds or fails
  local start=$SECONDS
  until ./compare.sh -q; do
    if (( SECONDS - start >= $1 )); then echo "not converged after $1s"; return 1; fi
    sleep 1
  done
  echo "converged in $(( SECONDS - start ))s"
}

cmd="${1:-}"; node="${2:-}"
case "$cmd" in
  cut)  docker network disconnect "$NET" "db$node" && echo "node $node partitioned" ;;
  heal) docker network connect "$NET" "db$node" && echo "node $node reconnected" ;;
  demo)
    other=1; [ "$node" = 1 ] && other=2
    echo "== creating a room on node $other and waiting for it to replicate"
    room=$(./seed.sh room "$other" partition-demo)
    wait_converged 30
    echo "== cutting node $node"
    docker network disconnect "$NET" "db$node"
    ./seed.sh messages "$node" "$room" 5
    ./seed.sh messages "$other" "$room" 5
    sleep 3
    ./compare.sh || true
    echo "== healing node $node"
    docker network connect "$NET" "db$node"
    wait_converged 60
    ./compare.sh
    ;;
  *) sed -n '2,7p' "$0"; exit 1 ;;
esac
