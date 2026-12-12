# Sync worker

## Database Syncing

### Workflow
Each database node has an accompanying syncing application that coordinates with the syncing apps of the other nodes to replicate database contents.
Replication status is stored in the `sync_state` table, which holds the last received items from each node.

Example: Node A is syncing with Node B
1. Node A consults its table to find which message it last received from Node B
2. Node A sends a request to Node B for all messages newer than the latest
3. Node A writes these messages to its own `messages` table, and updates the `sync_state` with the new latest message
4. Repeat process for rooms and subscriptions

Each node runs this process in a separate loop for each peer node, pausing 1 second before syncing with that peer again. Reads from a peer time out after 10 seconds, and an unreachable peer does not hold up the others.

### Configuration
Environment variables, all required:

| Variable | Meaning |
|---|---|
| `NODE_ID` | This node's ID |
| `PEERS` | The other nodes as `ID:ADDRESS,ID:ADDRESS`, e.g. `2:db2,3:db3` |
| `DB_USER`, `DB_PASSWORD`, `DB_NAME` | Login for the local database and the peers |

The worker connects to its own database at `localhost:5432`.

### How to Run
Locally, `make up` in the project root starts three databases, each with its own sync worker, along with the rest of the system.
On AWS, Terraform runs one worker next to each database node (see `terraform/README.md`).

### Scripts
Helper scripts are in `scripts/`. The most important command is `./partition.sh demo 3` which seeds the databases, partitions them, writes more data, heals the partition and checks that the data converges.