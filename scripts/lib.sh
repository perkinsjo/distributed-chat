# Shared helpers for the test scripts. Sourced, not run directly.
DB_USER="${DB_USER:-user}"
DB_NAME="${DB_NAME:-chatdb}"
NODES="${NODES:-1 2 3}"

# q NODE SQL: run SQL on node NODE's database, print bare results.
# Uses docker exec, so it works even while the node is partitioned.
q() {
  docker exec -i "db$1" psql -U "$DB_USER" -d "$DB_NAME" -qAt -v ON_ERROR_STOP=1 -c "$2"
}
