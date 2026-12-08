#!/usr/bin/env bash
# Failure drills, run against the local Docker Compose stack
# (Joseph's db1-db3 + sync1-sync3, plus the API).
# The API side of Sai's failure experiments: late arrival through sync, subscription
# versions, parallel flips, idempotent concurrency, partition, failover, total outage,
# recovery with convergence, and graceful shutdown.
#
# Usage:   make up && ./scripts/drills.sh [base_url]     (default http://localhost:8080)
# Needs:   the stack from docker-compose.yml running, curl, python3.
# Effects: pauses/stops/starts db1-3, restarts sync1-3 and stops/starts api. A trap
#          restarts everything on exit, even if a drill fails or you press Ctrl-C.
# Users are spread over the nodes (hash of the name), so each drill asks the API which
# node serves a user (the node number in its sync_token) instead of assuming db1.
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
# psqln <node> <sql>: run SQL directly on db<node> (Joseph's credentials).
psqln() { docker compose exec -T "db$1" psql -tA -U user -d chatdb -c "$2"; }
# get_as <user> <path>: GET as that user, body only.
get_as() { curl -s -m 5 "$BASE$2" -H "X-User-ID: $1"; }
# until_eq <seconds> <want> <user> <path> <python expr>: repeat the GET until expr == want.
until_eq() { local i; for ((i=0; i<$1*4; i++)); do [[ "$(get_as "$3" "$4" | jget "$5")" == "$2" ]] && return 0; sleep 0.25; done; return 1; }
# home <user>: the DB node serving that user right now, read from a sync_token. Needs $ROOM there.
home() { get_as "$1" "/rooms/$ROOM/messages?limit=1" | jget 'd["sync_token"].split(".")[1]'; }
# visible <user>: wait until sync has brought $ROOM to that user's node.
visible() { until_eq 15 "$ROOM" "$1" "/rooms/$ROOM" 'd["id"]' || bad "room never reached $1's node"; }
health() { curl -s -m 3 "$BASE/healthz"; }
# wait_health <python condition over d> <seconds>
wait_health() { local i; for ((i=0; i<$2*2; i++)); do [[ "$(health | jget "$1")" == "True" ]] && return 0; sleep 0.5; done; return 1; }
ALL_UP='d["db_nodes"]=={"1":"up","2":"up","3":"up"}'
# Each sync worker shares its database's network namespace (network_mode: service:dbN).
# After dbN is stopped and started it gets a new namespace, so syncN must be restarted.
restart_sync() { docker compose restart sync1 sync2 sync3 >/dev/null 2>&1; }

restore() {
  docker compose unpause db1 db2 db3 >/dev/null 2>&1
  docker compose start db1 db2 db3 api >/dev/null 2>&1
  restart_sync
}
trap restore EXIT

echo "== preflight"
if ! wait_health "$ALL_UP" 5; then
  echo "  API not healthy at $BASE with all 3 DB nodes up. Run 'make up' first."
  echo "  healthz: $(health)"
  trap - EXIT; exit 1
fi
ok "API up, db nodes 1-3 up"
expect "sync workers running" "$(docker compose ps --status running --services | grep -c '^sync')" 3

echo "== 1. late arrival: a message from the other side of a partition, delivered by sync"
ROOM=$(curl -s -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"drills"}' | jget 'd["id"]')
for b in one two three; do
  curl -s -o /dev/null -X POST "$BASE/rooms/$ROOM/messages" -H 'X-User-ID: alice' -H "$J" \
    -d "{\"id\":\"$(uuid7)\",\"body\":\"$b\"}"
done
until_eq 15 3 bob "/rooms/$ROOM/messages" 'len(d["messages"])' || bad "alice's messages never reached bob's node"
RESP=$(get_as bob "/rooms/$ROOM/messages")                                # what bob's client has
NEWEST=$(echo "$RESP" | jget 'd["messages"][0]["id"]')
TOKEN=$(echo "$RESP" | jget 'd["sync_token"]')
BOB=$(echo "$TOKEN" | cut -d. -f2)
OTHER=$(( BOB % 3 + 1 ))
info "bob is served by node $BOB; the late message is written on node $OTHER"
# Written on node $OTHER, dated 1 minute ago, as if during a partition. Real sync carries it.
psqln "$OTHER" "INSERT INTO messages (id, room_id, sender, body, created_at, origin_node)
       VALUES ('$(uuid7 -60000)', '$ROOM', 'carol', 'sent during the partition',
               now() - interval '1 minute', (SELECT node_id FROM node_info))" >/dev/null
until_eq 15 1 bob "/rooms/$ROOM/messages?since=$TOKEN" 'len(d["messages"])' \
  && ok "sync carried it from node $OTHER to node $BOB" || bad "it never reached node $BOB"
expect "after=<newest> misses it" \
  "$(get_as bob "/rooms/$ROOM/messages?after=$NEWEST" | jget 'len(d["messages"])')" 0
SINCE=$(get_as bob "/rooms/$ROOM/messages?since=$TOKEN")
expect "since=<token> finds it" "$(echo "$SINCE" | jget '[m["body"] for m in d["messages"]]')" \
  "['sent during the partition']"
NEWTOKEN=$(echo "$SINCE" | jget 'd["sync_token"]')
[[ -n "$NEWTOKEN" && "$NEWTOKEN" != "$TOKEN" ]] && ok "token advanced $TOKEN -> $NEWTOKEN" \
  || bad "token did not advance ($TOKEN -> $NEWTOKEN)"
expect "plain history puts it in its time position" \
  "$(get_as bob "/rooms/$ROOM/messages" | jget '[m["body"] for m in d["messages"]]')" \
  "['three', 'two', 'one', 'sent during the partition']"

echo "== 2. subscription versions: 6 flips ending in DELETE, then a no-op DELETE"
visible dave
for m in PUT DELETE PUT DELETE PUT DELETE; do
  curl -s -o /dev/null -X $m "$BASE/rooms/$ROOM/subscription" -H 'X-User-ID: dave'
done
DAVE=$(home dave)
Q="SELECT subscribed, version, changed_seq FROM subscriptions WHERE room_id='$ROOM' AND user_id='dave'"
ROW=$(psqln "$DAVE" "$Q")
expect "final row on dave's node $DAVE is unsubscribed" "${ROW%%|*}" f
info "version (wall_ms<<16 | counter) and changed_seq: ${ROW#*|}"
curl -s -o /dev/null -X DELETE "$BASE/rooms/$ROOM/subscription" -H 'X-User-ID: dave'
expect "no-op DELETE leaves version and changed_seq alone" "$(psqln "$DAVE" "$Q")" "$ROW"

echo "== 3. parallel flips: 40 concurrent subscribe/unsubscribe for one user"
visible erin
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
ALICE=$(home alice)
expect "one row on alice's node $ALICE" "$(psqln "$ALICE" "SELECT count(*) FROM messages WHERE id='$MID'")" 1
for ((i=0; i<60; i++)); do
  COPIES=$(for n in 1 2 3; do psqln "$n" "SELECT count(*) FROM messages WHERE id='$MID'"; done | xargs)
  [[ "$COPIES" == "1 1 1" ]] && break; sleep 0.25
done
expect "after sync, exactly one copy on each of db1 db2 db3" "$COPIES" "1 1 1"

echo "== 5. partition: alice's node $ALICE hangs (paused), POST /rooms twice"
docker compose pause "db$ALICE" >/dev/null 2>&1
for n in 1 2; do
  OUT=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' -m 10 -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"during-pause"}')
  expect "attempt $n served by another node" "${OUT% *}" 201
  info "took ${OUT#* }s"
done
info "1st may wait one DB_ATTEMPT_TIMEOUT (2s) unless the health checker already marked db$ALICE down"
expect "healthz shows node $ALICE down" "$(health | jget "d[\"db_nodes\"][\"$ALICE\"]")" down
docker compose unpause "db$ALICE" >/dev/null 2>&1
wait_health "$ALL_UP" 15 && ok "db$ALICE back up after unpause" || bad "db$ALICE not back up after unpause"

echo "== 6. sync token after failover: bob's node $BOB stopped, since=<node $BOB token>"
docker compose stop "db$BOB" >/dev/null 2>&1
wait_health "d[\"db_nodes\"][\"$BOB\"]==\"down\"" 15 || bad "health never marked db$BOB down"
CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/rooms/$ROOM/messages?since=$NEWTOKEN" -H 'X-User-ID: bob')
# Sync already copied the room to the other nodes, so the new node knows it but not the token.
expect "served by another node: 410 sync_token_expired" "$CODE" 410
RELIST=$(get_as bob "/rooms/$ROOM/messages" | jget 'd["sync_token"]')
[[ -n "$RELIST" && "$(echo "$RELIST" | cut -d. -f2)" != "$BOB" ]] \
  && ok "client re-lists and gets a token from the new node ($RELIST)" || bad "re-list after 410: token '$RELIST'"

echo "== 7. everything down: db1, db2, db3 stopped"
docker compose stop db1 db2 db3 >/dev/null 2>&1
wait_health 'all(v=="down" for v in d["db_nodes"].values())' 15 || true
OUT=$(curl -s -w '\n%{http_code} %{time_total}' -m 10 -X POST "$BASE/rooms" -H 'X-User-ID: alice' -H "$J" -d '{"name":"all-down"}')
LINE=$(echo "$OUT" | tail -n1)
expect "POST /rooms -> 503" "${LINE% *}" 503
expect "error code" "$(echo "$OUT" | sed '$d' | jget 'd["error"]["code"]')" unavailable
info "took ${LINE#* }s"
expect "healthz -> 503" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" 503

echo "== 8. recovery: start db1-3, restart sync1-3"
docker compose start db1 db2 db3 >/dev/null 2>&1
restart_sync
wait_health "$ALL_UP" 30 && ok "all 3 nodes back up" || bad "nodes not all up after 30s: $(health)"
UPS=$(docker compose logs --since 60s api 2>/dev/null | grep -c '"db node up"')
[[ "$UPS" -ge 3 ]] && ok "health checker logged 'db node up' x$UPS" || bad "'db node up' logged $UPS times, want >= 3"
for ((i=0; i<60; i++)); do bash ../scripts/compare.sh -q && break; sleep 0.5; done
bash ../scripts/compare.sh -q && ok "db1-db3 converged (Joseph's compare.sh)" \
  || { bad "db1-db3 did not converge in 30s"; bash ../scripts/compare.sh; }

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
