#!/usr/bin/env bash
# Checks that the frontend serves its pages and that /api/* reaches the Chat API with
# methods, bodies, status codes and headers intact. Run it with the web app and the API up.
# Usage: ./scripts/check-proxy.sh [web_base_url]     (default http://localhost:3000)
set -u
WEB=${1:-http://localhost:3000}
API="$WEB/api"
PASS=0; FAIL=0

# uuid7: build a UUIDv7 from the current ms timestamp + random bits (bash + od only).
uuid7() {
  local ms hex rnd
  ms=$(python3 -c 'import time;print(int(time.time()*1000))')
  hex=$(printf '%012x' "$ms")
  rnd=$(od -An -N10 -tx1 /dev/urandom | tr -d ' \n')
  printf '%s-%s-7%s-%x%s-%s\n' "${hex:0:8}" "${hex:8:4}" "${rnd:0:3}" \
    $(( (0x${rnd:3:1} & 0x3) | 0x8 )) "${rnd:4:3}" "${rnd:7:12}"
}

# check <label> <expected_status> <curl args...>   -> body in $BODY, headers in $HEAD
check() {
  local label=$1 want=$2; shift 2
  local hf; hf=$(mktemp)
  local out; out=$(curl -s -D "$hf" -w '\n%{http_code}' "$@")
  BODY=$(printf '%s' "$out" | sed '$d'); local got; got=$(printf '%s' "$out" | tail -n1)
  HEAD=$(cat "$hf"); rm -f "$hf"
  if [[ "$got" == "$want" ]]; then PASS=$((PASS+1)); printf '  ok   %-55s %s\n' "$label" "$got"
  else FAIL=$((FAIL+1)); printf '  FAIL %-55s got %s want %s  %s\n' "$label" "$got" "$want" "$BODY"; fi
}
expect() { # expect <label> <condition already evaluated: 0 = true>
  if [[ $2 == 0 ]]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"
  else FAIL=$((FAIL+1)); printf '  FAIL %s  %s\n' "$1" "$BODY"; fi
}
J=(-H 'Content-Type: application/json')

echo "== pages"
check "sign-in page"                                   200 "$WEB/"
check "rooms page"                                     200 "$WEB/rooms"
check "room page"                                      200 "$WEB/rooms/$(uuid7)"

echo "== proxy: health and errors"
check "GET /api/healthz"                               200 "$API/healthz"
grep -q '"db_nodes"' <<<"$BODY"; expect "healthz body has db_nodes" $?
check "missing identity -> 400 passes through"         400 "$API/rooms"
grep -q '"missing_identity"' <<<"$BODY"; expect "error body is the API's JSON" $?
check "unknown room -> 404"                            404 "$API/rooms/$(uuid7)?user=alice"

echo "== proxy: rooms"
ROOM=$(uuid7)
check "POST room -> 201"                               201 -X POST "${J[@]}" -d "{\"id\":\"$ROOM\",\"name\":\"proxy-check\"}" "$API/rooms?user=alice"
grep -qi "^location: /rooms/$ROOM" <<<"$HEAD"; expect "Location header forwarded" $?
check "same POST again -> 200 (idempotent)"            200 -X POST "${J[@]}" -d "{\"id\":\"$ROOM\",\"name\":\"proxy-check\"}" "$API/rooms?user=alice"
check "same id, other name -> 409"                     409 -X POST "${J[@]}" -d "{\"id\":\"$ROOM\",\"name\":\"other\"}" "$API/rooms?user=alice"
check "GET room"                                       200 "$API/rooms/$ROOM?user=alice"
check "list my rooms"                                  200 "$API/rooms?user=alice&subscribed=true&limit=5"
grep -q "$ROOM" <<<"$BODY"; expect "new room is in alice's rooms" $?

echo "== proxy: messages"
M1=$(uuid7)
check "send message -> 201"                            201 -X POST "${J[@]}" -d "{\"id\":\"$M1\",\"body\":\"hi from the proxy\"}" "$API/rooms/$ROOM/messages?user=alice"
check "resend same id -> 200"                          200 -X POST "${J[@]}" -d "{\"id\":\"$M1\",\"body\":\"hi from the proxy\"}" "$API/rooms/$ROOM/messages?user=alice"
NAME='Jos%C3%A9'
# José's home DB node is not alice's, so wait (up to 15 s) until sync has copied the room there.
for _ in $(seq 60); do
  [[ $(curl -s -o /dev/null -w '%{http_code}' "$API/rooms/$ROOM?user=$NAME") == 200 ]] && break; sleep 0.25
done
check "non-Latin-1 user via ?user= -> 201"             201 -X POST "${J[@]}" -d "{\"id\":\"$(uuid7)\",\"body\":\"hola\"}" "$API/rooms/$ROOM/messages?user=$NAME"
grep -q '"sender":"José"' <<<"$BODY"; expect "sender stored as José" $?
check "newest page"                                    200 "$API/rooms/$ROOM/messages?user=alice&limit=50"
TOKEN=$(python3 -c 'import json,sys;print(json.load(sys.stdin)["sync_token"])' <<<"$BODY" 2>/dev/null)
[[ "$TOKEN" =~ ^v1\.[0-9]+\.[0-9]+$ ]]; expect "newest page has a sync_token ($TOKEN)" $?
M2=$(uuid7)
check "send another"                                   201 -X POST "${J[@]}" -d "{\"id\":\"$M2\",\"body\":\"second\"}" "$API/rooms/$ROOM/messages?user=bob"
check "since=<token>"                                  200 "$API/rooms/$ROOM/messages?user=alice&since=$TOKEN"
grep -q "$M2" <<<"$BODY"; expect "since returns the new message" $?
NODE=$(cut -d. -f2 <<<"$TOKEN"); OTHER=$(( NODE % 3 + 1 ))
check "token from another node -> 410"                 410 "$API/rooms/$ROOM/messages?user=alice&since=v1.$OTHER.0"
check "before + since -> 400 invalid_cursor"           400 "$API/rooms/$ROOM/messages?user=alice&since=$TOKEN&before=$M2"

echo "== proxy: subscriptions"
check "PUT subscription (bob) -> 204"                  204 -X PUT "$API/rooms/$ROOM/subscription?user=bob"
check "DELETE subscription (bob) -> 204"               204 -X DELETE "$API/rooms/$ROOM/subscription?user=bob"
check "subscribers"                                    200 "$API/rooms/$ROOM/subscribers?user=alice"
grep -q '"alice"' <<<"$BODY" && ! grep -q '"bob"' <<<"$BODY"; expect "alice subscribed, bob not" $?

echo
echo "passed $PASS, failed $FAIL"
[[ $FAIL == 0 ]]
