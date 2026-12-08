#!/bin/sh
# Runs once, on first startup of an empty database, after 01-schema.sql.
# Sets this node's ID from the container's NODE_ID environment variable.
set -e
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" -c \
  "INSERT INTO node_info (node_id) VALUES (${NODE_ID})
   ON CONFLICT (singleton) DO UPDATE SET node_id = EXCLUDED.node_id"