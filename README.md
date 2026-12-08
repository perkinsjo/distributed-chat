# Distributed Chat


## Database Syncing

### Workflow
Each database node has an accompanying syncing application that coordinates with the syncing apps of the other nodes to replicate database contents.
Replication status is stored in the `sync_state` table, which holds the last received items from each node.

Example: Node A is syncing with Node B
    1. Node A consults it's table to find which message it last received from Node B
    2. Node A sends a request to Node B for all messages newer than the latest
    3. Node A writes these messages to it's own `messages` table, and updates the `sync_state` with the new latest message
    4. Repeat process for rooms and subscriptions

Each node runs this process in a separate loop for each peer node, pausing 1 second before syncing with that peer again. Reads from a peer time out after 10 seconds, and an unreachable peer does not hold up the others

### Configuration
Syncers are currently configured via environment vars:
NODE_ID: integer denoting this nodes ID
PEERS: String containing peer nodes in the form "PEER1_ID:DOMAIN_NAME,PEER2_ID:DOMAIN_NAME,..." (ex: "2:db2,3:db3")
DB_PASSWORD: password

### How to Run
In project root: `docker compose up --build --force-recreate -d` creates a system of 3 nodes (each DB/Node pair is on the same logical host)

### Scripts
Helper scripts are in `scripts/`. The most important command is `./partition.sh demo 3` which seeds the databases, partitions them, writes more data, heals the partition and checks that the data converges

### TODO
    - Terraform deployment
    - better config flow
    - configs for database login (database name/user/password/etc are all hardcoded)
    - batch limits?
    - testing