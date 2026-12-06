# Chat Web (frontend)

Next.js 16 frontend for Distributed Live Chat (Group 14). The browser only talks to this app:
every `/api/*` request is forwarded server-side to the Chat API (`API_URL`), so the API needs
no CORS. Owner: Ashutosh.

## Quick start

From the repo root, everything in Docker (databases, sync workers, API, realtime gateway, frontend):

| Command      | What it does                                                                  |
| ------------ | ----------------------------------------------------------------------------- |
| `make up`    | Starts it on http://localhost:3000 (`make up WEB_PORT=3001` if 3000 is taken) |
| `make proxy` | 30 checks: pages + every API call through `/api`                              |
| `make down`  | Stops everything and wipes the local databases                                |

Or the dev server with hot reload (Node 20.9+):

```bash
make up-api
make dev
```

Open a normal and a private window and sign in as two users. `alice` (db3), `dave` (db2) and
`sai` (db1) live on different database nodes, so their messages really go through sync.
`alice`, `bob` and `carol` are all on db3.

## Configuration

| Variable             | Where read          | Notes                                                                                                                           |
| -------------------- | ------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `API_URL`            | server, per request | Default `http://localhost:8080`. On AWS: `http://<alb-dns>`                                                                     |
| `NEXT_PUBLIC_WS_URL` | browser, build time | The realtime gateway: `ws://<alb-dns>/ws`, or `/ws` if it shares this app's host. Empty = poll. `make up` and `make dev` set it |
| `PORT`               | server              | Default 3000                                                                                                                    |

## How it uses the API

- **Identity:** `?user=<name>` on every call (browsers can't put non-Latin-1 names in a header).
- **IDs:** the client makes a UUIDv7 before the first attempt, and every retry reuses it.
- **Realtime:** one WebSocket per tab brings new messages, inbox previews, the Mentions count
  and typing bubbles. It reconnects by itself.
- **Catch-up:** each open room also polls `GET …/messages?since=<sync_token>`, every 10 s while
  the socket is live and you are subscribed, otherwise every 2 s. On `410` it re-lists the room
  and carries on with the new node's token.
- **Typing:** the composer calls `POST …/typing` at most every 3 s. A bubble goes away when the
  message arrives, or after 5 s.
- **Unread dots:** the last message you saw in each room is kept in this browser's localStorage.
- **Late arrivals:** a message whose ID is at least 2 s older than one already shown gets an
  amber ring and an "Arrived late" note.
- **Health:** the top bar polls `/healthz` every 3 s and shows each database node.
