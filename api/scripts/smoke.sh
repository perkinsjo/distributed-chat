#!/usr/bin/env bash
# End-to-end check of every endpoint and status code in api_doc.yaml.
# Usage: ./scripts/smoke.sh [base_url]     (default http://localhost:8080)
set -u
BASE=${1:-http://localhost:8080}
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

# check <label> <expected_status> <curl args...>   -> body in $BODY
check() {
  local label=$1 want=$2; shift 2
  local out; out=$(curl -s -w '\n%{http_code}' "$@")
  BODY=$(printf '%s' "$out" | sed '$d'); local got; got=$(printf '%s' "$out" | tail -n1)
  if [[ "$got" == "$want" ]]; then PASS=$((PASS+1)); printf '  ok   %-55s %s\n' "$label" "$got"
  else FAIL=$((FAIL+1)); printf '  FAIL %-55s got %s want %s  %s\n' "$label" "$got" "$want" "$BODY"; fi
}
J=(-H 'Content-Type: application/json')

echo "== health"
check "healthz (no identity needed)"                 200 "$BASE/healthz"

echo "== identity"
check "missing identity -> 400"                       400 "$BASE/rooms"
check "user via query param"                          200 "$BASE/rooms?user=alice"

echo "== rooms"
ROOM=$(uuid7)
check "create room with client id -> 201"             201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$ROOM\",\"name\":\"general\"}" "$BASE/rooms"
check "same id, same contents -> 200"                 200 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$ROOM\",\"name\":\"general\"}" "$BASE/rooms"
check "same id, different name -> 409"                409 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$ROOM\",\"name\":\"other\"}" "$BASE/rooms"
check "create room, server id -> 201"                 201 -X POST "${J[@]}" -H 'X-User-ID: bob' -d '{"name":"random"}' "$BASE/rooms"
check "v4 id -> 400"                                  400 -X POST "${J[@]}" -H 'X-User-ID: bob' -d '{"id":"550e8400-e29b-41d4-a716-446655440000","name":"x"}' "$BASE/rooms"
check "unknown field -> 400"                          400 -X POST "${J[@]}" -H 'X-User-ID: bob' -d '{"name":"x","extra":1}' "$BASE/rooms"
check "empty name -> 400"                             400 -X POST "${J[@]}" -H 'X-User-ID: bob' -d '{"name":""}' "$BASE/rooms"
check "get room -> 200"                               200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM"
check "get unknown room -> 404"                       404 -H 'X-User-ID: bob' "$BASE/rooms/$(uuid7)"
check "get room bad id -> 400"                        400 -H 'X-User-ID: bob' "$BASE/rooms/abc"
check "list rooms -> 200"                             200 -H 'X-User-ID: bob' "$BASE/rooms?limit=1"
[[ "$BODY" == *'"has_more":true'* ]] && echo "       has_more=true with limit=1 ✓" || { echo "       FAIL has_more"; FAIL=$((FAIL+1)); }
check "list subscribed rooms (alice) -> 200"          200 -H 'X-User-ID: alice' "$BASE/rooms?subscribed=true"
[[ "$BODY" == *"$ROOM"* ]] && echo "       creator auto-subscribed ✓" || { echo "       FAIL creator not subscribed"; FAIL=$((FAIL+1)); }
check "limit=0 -> 400"                                400 -H 'X-User-ID: bob' "$BASE/rooms?limit=0"

echo "== messages"
M1=$(uuid7)
check "send message -> 201"                           201 -X POST "${J[@]}" -H 'X-User-ID: bob' -d "{\"id\":\"$M1\",\"body\":\"hi alice\"}" "$BASE/rooms/$ROOM/messages"
check "resend identical -> 200"                       200 -X POST "${J[@]}" -H 'X-User-ID: bob' -d "{\"id\":\"$M1\",\"body\":\"hi alice\"}" "$BASE/rooms/$ROOM/messages"
check "same id, different body -> 409"                409 -X POST "${J[@]}" -H 'X-User-ID: bob' -d "{\"id\":\"$M1\",\"body\":\"changed\"}" "$BASE/rooms/$ROOM/messages"
check "missing message id -> 400"                     400 -X POST "${J[@]}" -H 'X-User-ID: bob' -d '{"body":"x"}' "$BASE/rooms/$ROOM/messages"
check "send to unknown room -> 404"                   404 -X POST "${J[@]}" -H 'X-User-ID: bob' -d "{\"id\":\"$(uuid7)\",\"body\":\"x\"}" "$BASE/rooms/$(uuid7)/messages"
M2=$(uuid7); M3=$(uuid7)
check "send 2nd -> 201"                               201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$M2\",\"body\":\"hey bob\"}" "$BASE/rooms/$ROOM/messages"
check "send 3rd -> 201"                               201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$M3\",\"body\":\"how are you\"}" "$BASE/rooms/$ROOM/messages"
check "list newest 2 -> 200"                          200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?limit=2"
[[ "$BODY" == *"$M3"*"$M2"* && "$BODY" == *'"has_more":true'* ]] && echo "       newest first + has_more ✓" || { echo "       FAIL order: $BODY"; FAIL=$((FAIL+1)); }
check "page before M2 -> 200"                         200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?before=$M2"
[[ "$BODY" == *"$M1"* && "$BODY" != *"$M2"* ]] && echo "       before cursor ✓" || { echo "       FAIL before: $BODY"; FAIL=$((FAIL+1)); }
check "after M1, limit 1 -> 200"                      200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?after=$M1&limit=1"
[[ "$BODY" == *"$M2"* && "$BODY" == *'"has_more":true'* ]] && echo "       after returns oldest-unseen first page ✓" || { echo "       FAIL after: $BODY"; FAIL=$((FAIL+1)); }
check "before+after -> 400"                           400 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?before=$M1&after=$M1"
check "bad cursor -> 400"                             400 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?before=zzz"

echo "== sync token (catch-up by arrival order)"
check "list returns a sync_token"                     200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?limit=1"
TOKEN=$(printf '%s' "$BODY" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("sync_token",""))')
[[ "$TOKEN" =~ ^v1\.[0-9]+\.[0-9]+$ ]] && echo "       token $TOKEN ✓" || { echo "       FAIL token: $BODY"; FAIL=$((FAIL+1)); }
check "after= page carries no token -> 200"          200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?after=$M1"
[[ "$BODY" != *sync_token* ]] && echo "       no sync_token on a cursor page ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "since=token, nothing new -> 200"               200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?since=$TOKEN"
[[ "$BODY" == *'"messages":[]'* && "$BODY" == *"\"sync_token\":\"$TOKEN\""* ]] && echo "       empty, same token ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
M4=$(uuid7)
check "send 4th -> 201"                               201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$M4\",\"body\":\"new one\"}" "$BASE/rooms/$ROOM/messages"
check "since=token -> the new message"                200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?since=$TOKEN"
[[ "$BODY" == *"$M4"* && "$BODY" != *"$M3"* && "$BODY" != *"\"sync_token\":\"$TOKEN\""* ]] && echo "       only M4, token advanced ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "token from another replica -> 410"             410 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?since=v1.99.0"
check "since + after -> 400"                          400 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?since=$TOKEN&after=$M1"
check "malformed token -> 400"                        400 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages?since=abc"

echo "== subscriptions"
check "subscribers (alice, bob) -> 200"               200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/subscribers"
[[ "$BODY" == *alice*bob* ]] && echo "       sender auto-subscribed ✓" || { echo "       FAIL subscribers: $BODY"; FAIL=$((FAIL+1)); }
check "unsubscribe bob -> 204"                        204 -X DELETE -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/subscription"
check "unsubscribe again (idempotent) -> 204"         204 -X DELETE -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/subscription"
check "subscribers (alice only) -> 200"               200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/subscribers"
[[ "$BODY" != *bob* ]] && echo "       bob removed ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "replayed send does NOT resubscribe -> 200"     200 -X POST "${J[@]}" -H 'X-User-ID: bob' -d "{\"id\":\"$M1\",\"body\":\"hi alice\"}" "$BASE/rooms/$ROOM/messages"
check "subscribers still alice only"                  200 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/subscribers"
[[ "$BODY" != *bob* ]] && echo "       replay left subscription alone ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "subscribe carol -> 204"                        204 -X PUT -H 'X-User-ID: carol' "$BASE/rooms/$ROOM/subscription"
check "subscribe carol again -> 204"                  204 -X PUT -H 'X-User-ID: carol' "$BASE/rooms/$ROOM/subscription"
check "subscribe unknown room -> 404"                 404 -X PUT -H 'X-User-ID: carol' "$BASE/rooms/$(uuid7)/subscription"

echo "== search, one message, stats, inbox, mentions"
TAG=$(uuid7); TAG=${TAG: -12} # unique text, so earlier runs don't match
R2=$(uuid7)
check "create room 'Deals 50% <tag>' -> 201"          201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$R2\",\"name\":\"Deals 50% $TAG\"}" "$BASE/rooms"
S1=$(uuid7)
check "carol mentions alice -> 201"                   201 -X POST "${J[@]}" -H 'X-User-ID: carol' -d "{\"id\":\"$S1\",\"body\":\"Hello @alice $TAG\"}" "$BASE/rooms/$R2/messages"
S2=$(uuid7)
check "alice replies -> 201"                          201 -X POST "${J[@]}" -H 'X-User-ID: alice' -d "{\"id\":\"$S2\",\"body\":\"all good\"}" "$BASE/rooms/$R2/messages"
check "search rooms, any case -> 200"                 200 -H 'X-User-ID: bob' "$BASE/rooms?q=deals%2050%25%20$TAG"
[[ "$BODY" == *"$R2"* && "$BODY" != *"$ROOM"* ]] && echo "       only the matching room ✓" || { echo "       FAIL room search: $BODY"; FAIL=$((FAIL+1)); }
check "a typed % is not a wildcard -> 200"            200 -H 'X-User-ID: bob' "$BASE/rooms?q=deals%25$TAG"
[[ "$BODY" == *'"rooms":[]'* ]] && echo "       no match ✓" || { echo "       FAIL wildcard: $BODY"; FAIL=$((FAIL+1)); }
check "q over 100 characters -> 400"                  400 -H 'X-User-ID: bob' "$BASE/rooms?q=$(printf 'a%.0s' {1..101})"
check "search messages -> 200"                        200 -H 'X-User-ID: bob' "$BASE/rooms/$R2/messages?q=HELLO"
[[ "$BODY" == *"$S1"* && "$BODY" != *"$S2"* && "$BODY" != *sync_token* ]] && echo "       only the match, no sync_token ✓" || { echo "       FAIL message search: $BODY"; FAIL=$((FAIL+1)); }
check "q + since -> 400"                              400 -H 'X-User-ID: bob' "$BASE/rooms/$R2/messages?q=hello&since=$TOKEN"
check "get one message -> 200"                        200 -H 'X-User-ID: bob' "$BASE/rooms/$R2/messages/$S1"
check "message from another room -> 404"              404 -H 'X-User-ID: bob' "$BASE/rooms/$ROOM/messages/$S1"
[[ "$BODY" == *message_not_found* ]] && echo "       message_not_found ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "message in unknown room -> 404"                404 -H 'X-User-ID: bob' "$BASE/rooms/$(uuid7)/messages/$S1"
[[ "$BODY" == *room_not_found* ]] && echo "       room_not_found ✓" || { echo "       FAIL: $BODY"; FAIL=$((FAIL+1)); }
check "bad message id -> 400"                         400 -H 'X-User-ID: bob' "$BASE/rooms/$R2/messages/abc"
check "room stats -> 200"                             200 -H 'X-User-ID: bob' "$BASE/rooms/$R2/stats"
[[ "$BODY" == *'"message_count":2,"subscriber_count":2,'*"$S2"* ]] && echo "       2 messages, 2 subscribers, last message ✓" || { echo "       FAIL stats: $BODY"; FAIL=$((FAIL+1)); }
check "stats of unknown room -> 404"                  404 -H 'X-User-ID: bob' "$BASE/rooms/$(uuid7)/stats"
check "inbox, newest activity first -> 200"           200 -H 'X-User-ID: alice' "$BASE/me/rooms?limit=1"
[[ "$BODY" == *"$R2"*"$S2"* ]] && echo "       room with its last message ✓" || { echo "       FAIL inbox: $BODY"; FAIL=$((FAIL+1)); }
check "inbox, next page -> 200"                       200 -H 'X-User-ID: alice' "$BASE/me/rooms?limit=1&before=$S2"
[[ "$BODY" == *"$ROOM"*"$M4"* ]] && echo "       the room before it ✓" || { echo "       FAIL inbox page: $BODY"; FAIL=$((FAIL+1)); }
check "alice's mentions -> 200"                       200 -H 'X-User-ID: alice' "$BASE/me/mentions?limit=1"
[[ "$BODY" == *"$R2"*"$S1"* ]] && echo "       carol's message, with its room ✓" || { echo "       FAIL mentions: $BODY"; FAIL=$((FAIL+1)); }
check "carol's mentions -> 200"                       200 -H 'X-User-ID: carol' "$BASE/me/mentions?q=$TAG"
[[ "$BODY" == *'"mentions":[]'* ]] && echo "       none ✓" || { echo "       FAIL mentions: $BODY"; FAIL=$((FAIL+1)); }

echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 ]]
