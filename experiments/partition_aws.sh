#!/usr/bin/env bash
# Experiments 4 and 5 on AWS: partition DB node 3 from nodes 1 and 2 while Locust runs,
# make conflicting subscription changes on both sides, heal, and record divergence and convergence.
# Run from experiments/, right after starting Locust. Uses ../terraform outputs and the lab SSH key.
set -euo pipefail

KEY=${KEY:-$HOME/Downloads/labsuser.pem}
PARTITION_AFTER=${PARTITION_AFTER:-60}
PARTITION_FOR=${PARTITION_FOR:-90}
OBSERVE_AFTER=${OBSERVE_AFTER:-90}
OUT=results

read -r -a PUB <<< "$(cd ../terraform && terraform output -json db_node_public_ips | tr -d '[]" ' | tr ',' ' ')"
read -r -a PRIV <<< "$(cd ../terraform && terraform output -json db_node_private_ips | tr -d '[]" ' | tr ',' ' ')"

on_node() { ssh -i "$KEY" -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new "ec2-user@${PUB[$1-1]}" "$2"; }
sql() { on_node "$1" "sudo docker exec -i postgres psql -U chat chat -qtA -v ON_ERROR_STOP=1" <<< "$2"; }
log() { echo "$(date +%H:%M:%S) $*" | tee -a "$OUT/exp4_times.txt"; }

# $1 = -I to add the rules, -D to remove them. Blocks node 3's worker reaching its peers,
# and its peers reaching node 3's Postgres. API traffic to node 3 is not affected.
partition_rules() {
  for peer in "${PRIV[0]}" "${PRIV[1]}"; do
    on_node 3 "sudo iptables $1 OUTPUT -d $peer -p tcp --dport 5432 -j DROP && sudo iptables $1 DOCKER-USER -s $peer -j DROP"
  done
}

poll() {
  echo "time,t,node1,node2,node3" > "$OUT/exp4_divergence.csv"
  local start; start=$(date +%s)
  while [ ! -f "$OUT/.stop_poll" ]; do
    local row="$(date +%H:%M:%S),$(( $(date +%s) - start ))"
    for n in 1 2 3; do row+=",$(sql $n 'select count(*) from messages' || echo)"; done
    echo "$row" >> "$OUT/exp4_divergence.csv"
    sleep 1
  done
}

ROOM=$(sql 1 "select id from rooms order by created_at limit 1")
sub() {
  sql "$1" "insert into subscriptions (room_id, user_id, subscribed, origin_node) values ('$ROOM', '$2', $3, $1)
            on conflict (room_id, user_id) do update set subscribed = excluded.subscribed, origin_node = excluded.origin_node"
}

rm -f "$OUT/.stop_poll"
log "start, room $ROOM"
sub 1 conflict-a true
sub 1 conflict-b true
poll & POLL_PID=$!

sleep "$PARTITION_AFTER"
partition_rules -I; log "partition: node 3 cut off from nodes 1 and 2"
sleep 20; sub 1 conflict-a false; sub 3 conflict-b false; log "node1 a=false, node3 b=false"
sleep 10; sub 3 conflict-a false; sub 3 conflict-b true;  log "node3 a=false, node3 b=true"
sleep 10; sub 3 conflict-a true;  sub 1 conflict-b false; log "node3 a=true, node1 b=false"
sleep $(( PARTITION_FOR - 40 ))
partition_rules -D; log "heal"

sleep "$OBSERVE_AFTER"
touch "$OUT/.stop_poll"; wait "$POLL_PID"; rm -f "$OUT/.stop_poll"
log "done"

echo "== subscriptions after heal (expected on every node: conflict-a true, conflict-b false)"
for n in 1 2 3; do
  echo "node $n:"
  sql "$n" "select user_id, subscribed, version, origin_node from subscriptions
            where room_id = '$ROOM' and user_id like 'conflict-%' order by user_id"
done | tee "$OUT/exp5_subscriptions.txt"