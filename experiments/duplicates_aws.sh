#!/usr/bin/env bash
# Experiment 6 on AWS: duplicate sends must store exactly one message.
#   1. 50 concurrent identical sends through the API (client retries)
#   2. same id, different body -> 409
#   3. the same message written directly to node 1 and node 3 at once (failover retry), then synced
# Run from experiments/ with the venv active. Uses ../terraform outputs and the lab SSH key.
set -euo pipefail

KEY=${KEY:-$HOME/Downloads/labsuser.pem}
OUT=results/exp6_duplicates.txt

ALB=$(cd ../terraform && terraform output -raw alb_url)
read -r -a PUB <<< "$(cd ../terraform && terraform output -json db_node_public_ips | tr -d '[]" ' | tr ',' ' ')"

on_node() { ssh -i "$KEY" -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new "ec2-user@${PUB[$1-1]}" "$2"; }
sql() { on_node "$1" "sudo docker exec -i postgres psql -U chat chat -qtA -v ON_ERROR_STOP=1" <<< "$2"; }
uuid7() { python3 -c 'from locustfile import uuid7; print(uuid7())'; }

USER_ID="dup-$(date +%s)"
ROOM=$(uuid7)
MSG=$(uuid7)
MSG2=$(uuid7)

{
echo "== setup: user $USER_ID, room $ROOM"
curl -s -o /dev/null -w "create room: %{http_code}\n" -X POST "$ALB/rooms" \
  -H "X-User-ID: $USER_ID" -H "Content-Type: application/json" \
  -d "{\"id\":\"$ROOM\",\"name\":\"duplicates\"}"
sleep 3

echo "== 1. 50 concurrent identical sends of message $MSG (expect 1x 201, 49x 200)"
seq 1 50 | xargs -P 50 -I{} curl -s -o /dev/null -w "%{http_code}\n" -X POST "$ALB/rooms/$ROOM/messages" \
  -H "X-User-ID: $USER_ID" -H "Content-Type: application/json" \
  -d "{\"id\":\"$MSG\",\"body\":\"same message\"}" | sort | uniq -c

echo "== 2. same id, different body (expect 409)"
curl -s -o /dev/null -w "%{http_code}\n" -X POST "$ALB/rooms/$ROOM/messages" \
  -H "X-User-ID: $USER_ID" -H "Content-Type: application/json" \
  -d "{\"id\":\"$MSG\",\"body\":\"different body\"}"

echo "== 3. message $MSG2 written directly to node 1 and node 3 at the same time"
for n in 1 3; do
  sql "$n" "insert into messages (id, room_id, sender, body, created_at, origin_node)
            values ('$MSG2', '$ROOM', '$USER_ID', 'failover retry', '2026-12-12T00:00:00Z', $n)
            on conflict (id) do nothing" &
done
wait
sleep 5

echo "== copies stored per node (expect 1 and 1 on every node)"
for n in 1 2 3; do
  echo "node $n: msg=$(sql $n "select count(*) from messages where id = '$MSG'")  msg2=$(sql $n "select count(*) from messages where id = '$MSG2'")"
done
} | tee "$OUT"