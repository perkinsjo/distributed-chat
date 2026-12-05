#!/usr/bin/env bash
# Insert test data on a specific node, the way the API would.
#
#   ./scripts/seed.sh room NODE [NAME]               creates a room, prints its id
#   ./scripts/seed.sh messages NODE ROOM_ID [COUNT]  posts COUNT messages as user-nodeN
#   ./scripts/seed.sh subscribe NODE ROOM_ID USER
#   ./scripts/seed.sh unsubscribe NODE ROOM_ID USER
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh

sub_sql() { # ROOM_ID USER SUBSCRIBED
  echo "INSERT INTO subscriptions (room_id, user_id, subscribed, origin_node)
        VALUES ('$1', '$2', $3, (SELECT node_id FROM node_info))
        ON CONFLICT (room_id, user_id) DO UPDATE
        SET subscribed = EXCLUDED.subscribed, origin_node = EXCLUDED.origin_node
        WHERE subscriptions.subscribed IS DISTINCT FROM EXCLUDED.subscribed;"
}

cmd="${1:-}"; node="${2:-}"
case "$cmd" in
  room)
    name="${3:-test-room}"
    q "$node" "WITH r AS (
           INSERT INTO rooms (id, name, created_by, created_at, origin_node)
           VALUES (uuidv7(), '$name', 'seed', now(), (SELECT node_id FROM node_info))
           RETURNING id)
         SELECT id FROM r;"
    ;;
  messages)
    room="$3"; count="${4:-5}"; user="user-node$node"
    q "$node" "BEGIN;
         INSERT INTO messages (id, room_id, sender, body, created_at, origin_node)
         SELECT uuidv7(), '$room', '$user', 'message ' || i || ' from node $node',
                now(), (SELECT node_id FROM node_info)
         FROM generate_series(1, $count) AS i;
         $(sub_sql "$room" "$user" true)
         COMMIT;" > /dev/null
    echo "node $node: posted $count messages to $room as $user"
    ;;
  subscribe|unsubscribe)
    room="$3"; user="$4"
    [ "$cmd" = subscribe ] && val=true || val=false
    q "$node" "$(sub_sql "$room" "$user" "$val")" > /dev/null
    echo "node $node: $cmd $user to $room"
    ;;
  *)
    sed -n '2,8p' "$0"; exit 1
    ;;
esac
