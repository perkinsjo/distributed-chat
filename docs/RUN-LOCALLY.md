# Run everything locally

**Contents:** [what you need](#what-you-need) · [start it](#start-it) ·
[the jobs](#the-jobs) · [commands](#commands) · [work on one part](#work-on-one-part) ·
[look inside](#look-inside) · [when something goes wrong](#when-something-goes-wrong)

---

## What you need

| Tool                           | Needed for                                      |
| ------------------------------ | ----------------------------------------------- |
| Docker Desktop (Compose 2.20+) | Everything                                      |
| `git`, `make`, `curl`          | Getting the code and starting it                |
| `python3`                      | `make smoke`, `make proxy`, `make drills`       |
| Node 22+                       | `make realtime`, `make lint`, `make dev`        |
| Go 1.25+                       | `make test`, `make lint`, running the API alone |

`make check` runs all the tests, so it needs everything in the table.

These ports must be free: **3000**, **8080**, **8081**, **5441**, **5442** and **5443**.

---

## Start it

**1. Start everything** (with Docker Desktop open)

```
make up
```

The first run downloads and builds everything, which takes a few minutes. After that it takes
seconds. It is done when it prints `Ready: http://localhost:3000`.

**2. Check it**

```
make ps
```

You should see ten containers that are `Up`, and this line with all three databases `up`:

```
{"db_nodes":{"1":"up","2":"up","3":"up"},"draining":false,"status":"OK"}
```

**3. Use it**

Open http://localhost:3000 and sign in as `alice`. Open a private window and sign in as `dave`.
They are on different databases. Every feature is explained in [FEATURES.md](FEATURES.md).

**4. Stop it**

| Command                                         | Your rooms and messages |
| ----------------------------------------------- | ----------------------- |
| `docker compose -f api/docker-compose.yml stop` | Kept                    |
| `make down`                                     | **Deleted**             |

`make up` starts it again after either one.

---

## The jobs

`make up` starts ten containers. The databases start first, and the rest follow once the
databases they need are ready.

| Job                       | What it does                                                                                                                         | Address                    | Code                                      |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ | -------------------------- | ----------------------------------------- |
| `db1`, `db2`, `db3`       | Three Postgres databases. Each one accepts reads and writes and holds a full copy of the data                                        | `localhost:5441` to `5443` | `db/`                                     |
| `sync1`, `sync2`, `sync3` | One sync worker per database. Every second it copies new rooms, messages and subscriptions from the other two databases into its own | none                       | `syncer/`                                 |
| `api`                     | The Chat API. Checks each request, picks the user's home database, and moves to another one if that is down                          | `localhost:8080`           | `api/`                                    |
| `redis`                   | Passes "new message" and "typing" events from the API to the gateway. Stores nothing                                                 | none                       | Ready-made image                          |
| `gateway`                 | The realtime gateway. Keeps a WebSocket open to each browser and pushes events to the room's subscribers                             | `localhost:8081`           | `api/cmd/gateway`, `api/internal/gateway` |
| `web`                     | The frontend. Serves the pages and forwards the browser's `/api` calls to the API                                                    | `localhost:3000`           | `web/`                                    |

**What happens to one message**

1. The browser sends it to `web`, which forwards it to `api`.
2. `api` saves it in the sender's home database and answers the browser.
3. `api` announces it on `redis`. `gateway` hears it and pushes it to subscribers who are online.
4. Within a second or two, the sync workers copy it to the other two databases.

**What happens if a job stops**

| Stopped          | What users notice                                                                  |
| ---------------- | ---------------------------------------------------------------------------------- |
| One database     | Its users are moved to another database. The chat stops only if all three are down |
| The sync workers | Each database keeps its own new messages. The others get them when sync is back    |
| `redis`          | No live pushes or typing bubbles. New messages can take up to 10 seconds to show   |
| `gateway`        | The top bar says **Reconnecting**. New messages show within about 2 seconds        |
| `api`            | Nothing loads or sends. The app keeps trying to reconnect                          |
| `web`            | The page doesn't open. The API still answers on port 8080                          |

---

## Commands

Run these in the repo root. `make` on its own lists them.

### Run

| Command                 | What it does                                                                 |
| ----------------------- | ---------------------------------------------------------------------------- |
| `make up`               | Builds and starts everything. Run it again after changing code; data is kept |
| `make up WEB_PORT=3001` | The same, with the frontend on port 3001                                     |
| `make up-api`           | Everything except the frontend                                               |
| `make ps`               | Shows the containers and the health of each database                         |
| `make logs S=api`       | Follows one job's logs. `S` is any job name. `Ctrl-C` stops watching         |
| `make dev`              | Frontend with hot reload                                                     |
| `make down`             | Stops everything and **deletes the local data**                              |

### Test

| Command         | What it checks                                                                              |
| --------------- | ------------------------------------------------------------------------------------------- |
| `make check`    | Starts everything, then runs every test below. Ends with `All checks passed`                |
| `make lint`     | Formatting and common mistakes in the Go and frontend code                                  |
| `make test`     | Go unit tests. The only test besides `lint` that doesn't need the app running               |
| `make smoke`    | 63 checks of the API: rooms, messages, search, retries and errors                           |
| `make proxy`    | 30 checks of the pages and of API calls made through the frontend                           |
| `make realtime` | 12 checks of who gets which live push                                                       |
| `make drills`   | 28 failure checks. Stops and restarts the databases and the API, so the chat is interrupted |
| `make compare`  | Whether all three databases hold the same data: `CONVERGED` or `DIVERGED`                   |

The tests leave their own rooms and messages behind. `make down` clears them.

### Break it on purpose

| Command                         | What it does                                                                                                  |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `make db-stop N=3`              | Stops db3                                                                                                     |
| `make db-start N=3`             | Starts db3 and restarts its sync worker                                                                       |
| `make failover`                 | Stops db3, creates a room as `alice` anyway, then starts db3 again                                            |
| `make sync-stop`                | Stops all sync workers, so the databases drift apart                                                          |
| `make sync-start`               | Starts them again, and the missing messages arrive                                                            |
| `./scripts/partition.sh demo 3` | Cuts db3 off the network, writes on both sides, reconnects it, and times how long the databases take to match |
| `./scripts/partition.sh cut 3`  | Only cuts db3 off                                                                                             |
| `./scripts/partition.sh heal 3` | Reconnects it                                                                                                 |

---

## Work on one part

**Frontend, with hot reload**

```
make up-api
make dev
```

Open http://localhost:3000. `make up` goes back to the container.

**API, outside Docker**

```
make up-api
cd api
make run
```

Use `make dev` in a second terminal for the frontend, because the `web` container can't reach this
API. There are no live pushes in this setup, so new messages can take up to 10 seconds to show.
`Ctrl-C` and then `make up` goes back to the container.

**Databases and sync only**

```
docker compose up --build -d
```

**Rebuild one job**

```
docker compose -f api/docker-compose.yml up -d --build gateway
```

---

## Look inside

**Call the API**

```
curl -H 'X-User-ID: alice' localhost:8080/rooms
```

**Open a database** (`\q` to leave)

```
docker exec -it db1 psql -U user -d chatdb
```

From another program: host `localhost`, port `5441`, `5442` or `5443`, user `user`, password
`password`, database `chatdb`.

All API settings are in [api/README.md](../api/README.md#configuration), the frontend's in
[web/README.md](../web/README.md#configuration), and every endpoint is in
[design/api_doc.yaml](../design/api_doc.yaml).

---
