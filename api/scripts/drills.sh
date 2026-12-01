#!/usr/bin/env bash
# Failure drills from Guide §6.3, run against the local Docker Compose stack.
# The API side of Sai's failure experiments: late arrival, subscription versions,
# parallel flips, idempotent concurrency, partition, failover, total outage,
# recovery and graceful shutdown.
#
# Usage:   make up && ./scripts/drills.sh [base_url]     (default http://localhost:8080)
# Needs:   the stack from docker-compose.yml running, curl, python3.
# Effects: pauses/stops/starts db1-3 and stops/starts api. A trap restarts everything
#          on exit, even if a drill fails or you press Ctrl-C.
set -u
cd "$(dirname "$0")/.."            # run docker compose next to docker-compose.yml
BASE=${1:-http://localhost:8080}
PASS=0; FAIL=0
J='Content-Type: application/json'

ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
expect() { [[ "$2" == "$3" ]] && ok "$1 ($2)" || bad "$1: got '$2' want '$3'"; }
info() { printf '       %s\n' "$1"; }

# uuid7 [offset_ms]: a UUIDv7 for now + offset (negative = in the past).
uuid7() { python3 -c 'import os,sys,time;ms=int(time.time()*1000)+int(sys.argv[1]);b=bytearray(ms.to_bytes(6,"big")+os.urandom(10));b[6]=(b[6]&0x0f)|0x70;b[8]=(b[8]&0x3f)|0x80;h=b.hex();print(f"{h[:8]}-{h[8:12]}-{h[12:16]}-{h[16:20]}-{h[20:]}")' "${1:-0}"; }
# jget <python expr over d>: read JSON on stdin, print the expression, or "" if it isn't JSON.
jget() { python3 -c "import sys,json
try: d=json.load(sys.stdin)
except Exception: sys.exit(0)
print($1)" 2>/dev/null; }
psql1() { docker compose exec -T db1 psql -tA -U chat -d chat -c "$1"; }
health() { curl -s -m 3 "$BASE/healthz"; }
# wait_health <python condition over d> <seconds>
wait_health() { local i; for ((i=0; i<$2*2; i++)); do [[ "$(health | jget "$1")" == "True" ]] && return 0; sleep 0.5; done; return 1; }
ALL_UP='d["db_nodes"]=={"1":"up","2":"up","3":"up"}'

restore() {
  docker compose unpause db1 >/dev/null 2>&1
  docker compose start db1 db2 db3 api >/dev/null 2>&1
}
trap restore EXIT

echo "== preflight"
if ! wait_health "$ALL_UP" 5; then
  echo "  API not healthy at $BASE with all 3 DB nodes up. Run 'make up' first."
  echo "  healthz: $(health)"
  trap - EXIT; exit 1
fi
ok "API up, db nodes 1-3 up"

echo "== 1. late arrival: a message synced in 'from the past'"
ROOM=$(curl -s -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"drills"}' | jget 'd["id"]')
for b in one two three; do
  curl -s -o /dev/null -X POST "$BASE/rooms/$ROOM/messages" -H 'X-User-ID: alice' -H "$J" \
    -d "{\"id\":\"$(uuid7)\",\"body\":\"$b\"}"
done
RESP=$(curl -s "$BASE/rooms/$ROOM/messages" -H 'X-User-ID: bob')          # what bob's client has
NEWEST=$(echo "$RESP" | jget 'd["messages"][0]["id"]')
TOKEN=$(echo "$RESP" | jget 'd["sync_token"]')
# Play the sync worker: insert a message written 1 minute ago on the other side of a partition.
psql1 "INSERT INTO messages (id, room_id, sender, body, created_at, origin_node)
       VALUES ('$(uuid7 -60000)', '$ROOM', 'carol', 'sent during the partition',
               now() - interval '1 minute', 2)" >/dev/null
expect "after=<newest> misses it" \
  "$(curl -s "$BASE/rooms/$ROOM/messages?after=$NEWEST" -H 'X-User-ID: bob' | jget 'len(d["messages"])')" 0
SINCE=$(curl -s "$BASE/rooms/$ROOM/messages?since=$TOKEN" -H 'X-User-ID: bob')
expect "since=<token> finds it" "$(echo "$SINCE" | jget '[m["body"] for m in d["messages"]]')" \
  "['sent during the partition']"
NEWTOKEN=$(echo "$SINCE" | jget 'd["sync_token"]')
[[ -n "$NEWTOKEN" && "$NEWTOKEN" != "$TOKEN" ]] && ok "token advanced $TOKEN -> $NEWTOKEN" \
  || bad "token did not advance ($TOKEN -> $NEWTOKEN)"
expect "plain history puts it in its time position" \
  "$(curl -s "$BASE/rooms/$ROOM/messages" -H 'X-User-ID: bob' | jget '[m["body"] for m in d["messages"]]')" \
  "['three', 'two', 'one', 'sent during the partition']"

echo "== 2. subscription versions: 6 flips ending in DELETE, then a no-op DELETE"
for m in PUT DELETE PUT DELETE PUT DELETE; do
  curl -s -o /dev/null -X $m "$BASE/rooms/$ROOM/subscription" -H 'X-User-ID: dave'
done
Q="SELECT subscribed, version, changed_seq FROM subscriptions WHERE room_id='$ROOM' AND user_id='dave'"
ROW=$(psql1 "$Q")
expect "final row is unsubscribed" "${ROW%%|*}" f
info "version (wall_ms<<16 | counter) and changed_seq: ${ROW#*|}"
curl -s -o /dev/null -X DELETE "$BASE/rooms/$ROOM/subscription" -H 'X-User-ID: dave'
expect "no-op DELETE leaves version and changed_seq alone" "$(psql1 "$Q")" "$ROW"

echo "== 3. parallel flips: 40 concurrent subscribe/unsubscribe for one user"
CODES=$(for i in $(seq 1 40); do
  m=$([[ $((i % 2)) == 0 ]] && echo PUT || echo DELETE)
  curl -s -o /dev/null -w '%{http_code}\n' -X $m "$BASE/rooms/$ROOM/subscription" -H 'X-User-ID: erin' &
done; wait)
expect "all 40 answered 204" "$(echo "$CODES" | sort | uniq -c | awk '{print $1"x"$2}' | xargs)" "40x204"

echo "== 4. idempotency under concurrency: 50 parallel identical sends"
MID=$(uuid7)
CODES=$(for i in $(seq 1 50); do
  curl -s -o /dev/null -w '%{http_code}\n' -X POST "$BASE/rooms/$ROOM/messages" -H 'X-User-ID: alice' -H "$J" \
    -d "{\"id\":\"$MID\",\"body\":\"same\"}" &
done; wait)
expect "exactly one 201, the rest 200" "$(echo "$CODES" | sort | uniq -c | awk '{print $1"x"$2}' | xargs)" "49x200 1x201"
expect "one row in the database" "$(psql1 "SELECT count(*) FROM messages WHERE id='$MID'")" 1

echo "== 5. partition: db1 hangs (paused), POST /rooms twice"
docker compose pause db1 >/dev/null 2>&1
for n in 1 2; do
  OUT=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' -m 10 -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"during-pause"}')
  expect "attempt $n served by another node" "${OUT% *}" 201
  info "took ${OUT#* }s"
done
info "1st may wait one DB_ATTEMPT_TIMEOUT (2s) unless the health checker already marked db1 down"
expect "healthz shows node 1 down" "$(health | jget 'd["db_nodes"]["1"]')" down
docker compose unpause db1 >/dev/null 2>&1
wait_health "$ALL_UP" 15 && ok "db1 back up after unpause" || bad "db1 not back up after unpause"

echo "== 6. sync token after failover: db1 stopped, since=<db1 token>"
docker compose stop db1 >/dev/null 2>&1
wait_health 'd["db_nodes"]["1"]=="down"' 15 || bad "health never marked db1 down"
CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/rooms/$ROOM/messages?since=$NEWTOKEN" -H 'X-User-ID: bob')
# Locally nothing syncs, so node 2 has never heard of the room: 404. On AWS with sync
# running, node 2 has the room and answers 410 sync_token_expired instead.
[[ "$CODE" == 404 || "$CODE" == 410 ]] && ok "served by another node: $CODE (404 locally, 410 once sync runs)" \
  || bad "since after failover: got $CODE want 404 or 410"

echo "== 7. everything down: db1, db2, db3 stopped"
docker compose stop db2 db3 >/dev/null 2>&1
wait_health 'all(v=="down" for v in d["db_nodes"].values())' 15 || true
OUT=$(curl -s -w '\n%{http_code} %{time_total}' -m 10 -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"all-down"}')
LINE=$(echo "$OUT" | tail -n1)
expect "POST /rooms -> 503" "${LINE% *}" 503
expect "error code" "$(echo "$OUT" | sed '$d' | jget 'd["error"]["code"]')" unavailable
info "took ${LINE#* }s"
expect "healthz -> 503" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" 503

echo "== 8. recovery: start db1-3"
docker compose start db1 db2 db3 >/dev/null 2>&1
wait_health "$ALL_UP" 30 && ok "all 3 nodes back up" || bad "nodes not all up after 30s: $(health)"
UPS=$(docker compose logs --since 60s api 2>/dev/null | grep -c '"db node up"')
[[ "$UPS" -ge 3 ]] && ok "health checker logged 'db node up' x$UPS" || bad "'db node up' logged $UPS times, want >= 3"

echo "== 9. graceful shutdown: stop the api container"
docker compose stop api >/dev/null 2>&1
docker compose logs --tail 20 api 2>/dev/null | grep -q '"shutting down"' && ok "logged 'shutting down'" || bad "no 'shutting down' log line"
CID=$(docker compose ps -aq api)
expect "exit code" "$(docker inspect -f '{{.State.ExitCode}}' "$CID")" 0
docker compose start api >/dev/null 2>&1
wait_health "$ALL_UP" 30 && ok "api restarted and healthy" || bad "api not healthy after restart"

trap - EXIT
echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL == 0 ]]
