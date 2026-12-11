#!/usr/bin/env bash
# Write test messages directly to one DB node.
#
#   ./aws-write.sh NODE [COUNT] [ROOM_ID]
#
# NODE is 1-3. Creates a new room on that node unless ROOM_ID is given.
set -euo pipefail

NODES=(100.52.189.18 100.53.100.102 98.92.234.77)   # db_node_public_ips; update after a lab restart
node="${1:?usage: $0 NODE [COUNT] [ROOM_ID]}"
count="${2:-5}"
room="${3:-}"
ip="${NODES[$node-1]}"

psql_on_node() {
  ssh -i labsuser.pem -o StrictHostKeyChecking=accept-new "ec2-user@$ip" \
    "sudo docker exec -i postgres psql -U chat chat -qAt -v ON_ERROR_STOP=1"
}

# Postgres 16 has no uuidv7(): a random UUID with the current time in its first 48 bits
UUIDV7="encode(set_bit(set_bit(overlay(uuid_send(gen_random_uuid()) placing substring(int8send(floor(extract(epoch from clock_timestamp()) * 1000)::bigint) from 3) from 1 for 6), 52, 1), 53, 1), 'hex')::uuid"

if [ -z "$room" ]; then
  room=$(psql_on_node <<SQL
WITH r AS (
  INSERT INTO rooms (id, name, created_by, created_at, origin_node)
  VALUES ($UUIDV7, 'aws-test', 'seed', now(), (SELECT node_id FROM node_info))
  RETURNING id)
SELECT id FROM r;
SQL
)
  echo "created room $room on node $node"
fi

psql_on_node <<SQL
BEGIN;
INSERT INTO messages (id, room_id, sender, body, created_at, origin_node)
SELECT $UUIDV7, '$room', 'user-node$node', 'message ' || i || ' from node $node',
       now(), (SELECT node_id FROM node_info)
FROM generate_series(1, $count) AS i;
INSERT INTO subscriptions (room_id, user_id, subscribed, origin_node)
VALUES ('$room', 'user-node$node', true, (SELECT node_id FROM node_info))
ON CONFLICT (room_id, user_id) DO UPDATE
SET subscribed = EXCLUDED.subscribed, origin_node = EXCLUDED.origin_node
WHERE subscriptions.subscribed IS DISTINCT FROM EXCLUDED.subscribed;
COMMIT;
SQL

echo "posted $count messages to room $room on node $node as user-node$node"