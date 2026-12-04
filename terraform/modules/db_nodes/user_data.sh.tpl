#!/bin/bash
set -x
dnf install -y docker
systemctl enable --now docker

mkdir -p /opt/chat
cat > /opt/chat/schema.sql <<'SCHEMA_EOF'
${schema}
SCHEMA_EOF

docker run -d --name postgres --restart always -p 5432:5432 \
  -e POSTGRES_USER=${db_user} \
  -e POSTGRES_PASSWORD=${db_password} \
  -e POSTGRES_DB=${db_name} \
  -v pgdata:/var/lib/postgresql/data \
  -v /opt/chat/schema.sql:/docker-entrypoint-initdb.d/01-schema.sql:ro \
  postgres:16-alpine -c max_connections=${max_connections}

# sync worker goes here once it's ready, node ${node_id}, peers ${peers}