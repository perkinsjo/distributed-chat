# Chat API

The Go REST service for Distributed Live Chat (Group 14). It is stateless: it runs as ECS
tasks behind the ALB, connects directly to all three Postgres leaders, and fails over
between them when one is down. Owner: Ashutosh.

**Status (Dec 5):** all 8 operations in [`design/api_doc.yaml`](../design/api_doc.yaml) plus
`/healthz` are implemented. Verified locally on Joseph's `sync-application` cluster
(`db/schema.sql`, sync1-sync3): unit tests pass, `smoke.sh` 45/45, `drills.sh` 28/28.

---

## Quick start

Needs Docker Desktop (Compose v2), `curl` and `python3`. Go 1.25+ only for `make run`, `make test` and `make check` (which also needs Node 20.9+).

From the repo root:

| Target                          | What it does                                                |
| ------------------------------- | ----------------------------------------------------------- |
| `make`                          | Lists all commands                                          |
| `make up`                       | Starts db1-db3, sync1-sync3, API (:8080), frontend (:3000)  |
| `make check`                    | Runs every test: lint, unit, API, frontend, failure drills  |
| `make down`                     | Stops everything and wipes the local databases              |
| `make up-api`                   | The stack without the frontend                              |
| `make smoke` / `make drills`    | End-to-end checks / failure drills                          |
| `make ps` / `make logs`         | Container and node health / the API's JSON logs             |
| `make failover`                 | Stops db3 and shows the API still serving from another node |
| `make compare`                  | Joseph's `compare.sh`: row counts + hash per node           |
| `cd api && make run`            | Runs the API on your machine against the Compose databases  |
| `cd api && make vet`            | `gofmt` + `go vet`                                          |
| `./scripts/smoke.sh <base_url>` | Works against any deployment, e.g. `http://<alb-dns>`       |

> **Local stack:** `docker-compose.yml` pulls in the repo-root `docker-compose.yml` (Joseph's
> three Postgres 18 nodes, `db/schema.sql`, and one sync worker per node) with `include`, and
> adds the API and the frontend. Sync runs, so users are spread over the nodes like on AWS, and a room
> that was just created can `404` for a user on another node until sync copies it.
> `docker compose up` in the repo root still starts only the databases and sync workers. Both
> use the project name `distributed-chat`, so they share those containers.

---

## The API at a glance

Identity comes from the `X-User-ID` header or the `?user=` query parameter (1–64 chars). There is no authentication.

| Method           | Path                           | Notes                                                        |
| ---------------- | ------------------------------ | ------------------------------------------------------------ |
| `POST`           | `/rooms`                       | Optional client `id`; subscribes the creator                 |
| `GET`            | `/rooms`                       | Newest first; `subscribed=true`, `limit`, `before`           |
| `GET`            | `/rooms/{roomId}`              |                                                              |
| `GET`            | `/rooms/{roomId}/messages`     | Newest first; `before`, `after`, or `since`                  |
| `POST`           | `/rooms/{roomId}/messages`     | `id` required; subscribes the sender in the same transaction |
| `PUT` / `DELETE` | `/rooms/{roomId}/subscription` | Idempotent, `204`                                            |
| `GET`            | `/rooms/{roomId}/subscribers`  |                                                              |
| `GET`            | `/healthz`                     | No identity needed                                           |

**IDs and retries.** IDs must be UUIDv7; a v4 gets `400`. Sending the same ID with identical
contents returns `200` and the existing resource. The same ID with different contents
returns `409 id_conflict`. Retries must reuse the original ID, so they can never duplicate.

**Errors.** Every error body is `{"error":{"code":"…","message":"…"}}`.

| Status | Codes                                                                |
| ------ | -------------------------------------------------------------------- |
| 400    | `invalid_request`, `missing_identity`, `invalid_cursor`              |
| 404    | `room_not_found` (can be transient for a room that was just created) |
| 409    | `id_conflict`                                                        |
| 410    | `sync_token_expired`                                                 |
| 503    | `unavailable` (no database node reachable)                           |

**Catching up on late messages (`sync_token`).** When a partition heals, sync can deliver
messages with _older_ IDs, which `after=` never returns. To find them:

1. The newest page (no cursor) includes a `sync_token`, e.g. `v1.1.57`.
2. `GET …/messages?since=<token>` returns every message that _arrived_ on that node after
   the token, oldest arrival first, plus a new token. Late messages are included.
3. A token works only on the node that issued it. Any other node answers
   `410 sync_token_expired`. The client then does one plain list and continues with that page's token.

`since` can't be combined with `before` or `after` (`400 invalid_cursor`).

**Which database node serves a request.** Each user has a home node, `fnv32a(user) mod N`
over the nodes sorted by ID. Every API task picks the same home for the same user, which
gives read-your-writes and keeps the user's `sync_token` valid. If the home node is down,
or doesn't answer within `DB_ATTEMPT_TIMEOUT`, the request moves to the next healthy node.
A background checker reads `node_info` on every node every `DB_HEALTH_INTERVAL`.

**Health and shutdown.** `/healthz` returns `200` while at least one database node is up,
and `503` otherwise. The body shows each node's status:
`{"status":"OK","draining":false,"db_nodes":{"1":"up","2":"up","3":"up"}}`.
On `SIGTERM`, `/healthz` switches to `503` first, so the ALB stops sending traffic.
Requests already in flight then get up to `SHUTDOWN_TIMEOUT` to finish.

**Logs.** The API writes one JSON line per request to stdout, with `route`, `status`,
`duration_ms`, `user` and `request_id`. An incoming `X-Request-ID` is reused and echoed back.

---

## Configuration

| Variable             | Default      | Notes                                                                                                                                                                            |
| -------------------- | ------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `DB_NODES`           | **required** | `1=postgres://…,2=postgres://…,3=postgres://…`. Each number must equal that database's `node_info.node_id` (a mismatch is logged). It picks the home node and labels sync tokens |
| `DB_PREFERRED_NODE`  | unset        | Sends every user to one node. Debugging only; **leave unset** (locally too, now that sync runs)                                                                                  |
| `PORT`               | `8080`       |                                                                                                                                                                                  |
| `DB_MAX_CONNS`       | `10`         | Pool size per database node, per task                                                                                                                                            |
| `DB_ATTEMPT_TIMEOUT` | `2s`         | How long to wait on one node before failing over                                                                                                                                 |
| `DB_HEALTH_INTERVAL` | `2s`         | How often each node is checked                                                                                                                                                   |
| `SHUTDOWN_TIMEOUT`   | `10s`        | Graceful drain on `SIGTERM`                                                                                                                                                      |
| `LOG_LEVEL`          | `info`       | `debug`, `info`, `warn` or `error`                                                                                                                                               |
| `REDIS_ADDR`         | unset        | Read but not used yet. The realtime publisher is a no-op until the gateway exists                                                                                                |

---

## Code layout

```
api/
├── main.go                 config → DB cluster → HTTP server → graceful shutdown
├── internal/config/        environment variables → Config
├── internal/store/         all SQL; cluster.go = pools, health checks, home node, failover
├── internal/api/           HTTP only: routes, handlers, validation, error mapping, middleware
├── internal/events/        realtime publisher interface (no-op for now)
├── internal/test/          unit tests (export.go files expose internals to them)
├── scripts/                smoke.sh, drills.sh
├── schema.sql              exact copy of ../db/schema.sql, read only by Terraform's EC2 bootstrap
└── Dockerfile, docker-compose.yml, Makefile
```

---

## Notes for each teammate

### Joseph (database / sync)

- **What the API writes:**
  - `rooms(id, name, created_by, created_at, origin_node)`
  - `messages(id, room_id, sender, body, created_at, origin_node)`
  - `subscriptions(room_id, user_id, subscribed, origin_node)`

  `origin_node` is always `(SELECT node_id FROM node_info)`, as your schema asks. It never
  writes `changed_seq` or `version`; your triggers own them.

- **Keep `stamp_changed_seq` firing on rows the sync worker copies in.** `since=` depends on
  it, so please don't use `session_replication_role = replica` or `DISABLE TRIGGER`.
- **The same row can exist on two nodes with different `origin_node`.** An API failover
  retry can write identical contents to two nodes. That's expected, not a conflict. Your
  worker keeps the lower `origin_node` and logs `ID collision`. That update gives the row a
  new `changed_seq`, so `since=` can return the message once more; clients dedupe by ID.
- **Indexes:** `messages (room_id, id)` and `subscriptions (user_id) WHERE subscribed` are in
  `db/schema.sql` now. Still missing, for `since=` and the `sync_token` lookup:
  ```sql
  CREATE INDEX ON messages (room_id, changed_seq);
  ```
- **`api/schema.sql` is a byte-for-byte copy of `db/schema.sql`,** kept only because
  Terraform reads `../api/schema.sql`. Local Compose uses `db/schema.sql`.
- **Sync locally:** `make up` runs your workers; `make drills` passes, and drill 6 now answers
  `410`. The drills restart `syncN` after starting `dbN` again, because the worker shares
  the database's network namespace and is otherwise left with no network.

### Sukanya (infrastructure)

- **Image:** build with `docker build -t chat-api ./api` from the repo root. The container listens on port **8080**.
- **ALB health check:** `GET /healthz`, healthy = `200`, no header needed.
- **Environment:** use the table above, with `DB_PREFERRED_NODE` **unset**.
- **Node IDs:** each EC2 database needs its own `node_info.node_id` (1, 2, 3) matching its
  `DB_NODES` number. `schema.sql` inserts `1`; Joseph's `db/init/02-node-id.sh` sets it from
  `NODE_ID`. Without that every node writes `origin_node = 1`, and the API logs
  `db node_info.node_id does not match DB_NODES`.
- **Sync worker:** one per database node (`syncer/`), with `NODE_ID` and `PEERS`.
- **Timeouts:**
  - ALB idle timeout 60 s. The API's keep-alive is 75 s and must stay longer.
  - Deregistration delay about 15 s, and ECS `stopTimeout` at least 15 s.
- **Logs:** the `awslogs` driver. The lines are JSON, so Logs Insights can query fields directly.
- **Network:** security groups must let tasks reach all 3 database nodes on 5432.
- **Postgres `max_connections`** on each node must be at least
  max tasks × `DB_MAX_CONNS`, plus the sync workers.
- **After deploying:** run `./scripts/smoke.sh http://<alb-dns>`. A read of another user's
  brand-new room can `404` briefly on AWS, because the two users may have different home
  nodes. Re-run if that happens.

### Sai (testing)

- **IDs:** send UUIDv7s (`uuid.uuid7()` in Python 3.14+) and **reuse the same ID on retries**.
- **Counting errors:** a `404` on a just-created room is eventual consistency, not a failure.
  Expect `503` only when every database node is down.
- **Catch-up loop:** keep the `sync_token` from the first plain list and poll with
  `?since=`. Replace the token with each response's new one. On `410`, do one plain list
  and continue from its token.
- **Late arrivals metric:** messages that `since` returns with an ID older than the newest
  one already seen are late arrivals. Counting them per partition gives a number for the report.
- **Scripts:** `smoke.sh` runs against any base URL. `drills.sh` is local only, because it
  drives Docker Compose.

---

## Known limitations

- No authentication: `X-User-ID` is trusted.
- Read-your-writes holds only while your home node is up. After a failover, a room you just
  created can `404` until sync catches up.
- A `sync_token` is tied to one node, so a failover costs the client one extra request (`410`, then re-list).
- Writes on a node are serialized by the advisory lock in the schema's trigger. That's safe,
  but it caps write throughput per node.
- Subscription conflicts are last-writer-wins (the team hasn't decided on add-wins yet).
- Each API task tracks database health on its own, so two tasks can briefly disagree.
