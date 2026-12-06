# Live Chat: what the app does

A tour of every feature: what you see, how it works, and how to try it.

Live Chat is a group chat app. People create rooms, send messages and see replies right away.
Behind it are three databases that each accept writes and copy changes to each other, so the
chat keeps working when one of them goes down.

**Try it yourself:** run `make up` in the repo root and open http://localhost:3000. Open a second
private window for a second user. These three names are stored on three different databases, so
their messages really do travel between them:

| User    | Home database |
| ------- | ------------- |
| `alice` | db3           |
| `dave`  | db2           |
| `liam`  | db1           |

**Contents**

- Chatting: [sign in](#1-sign-in) · [rooms](#2-rooms) · [messages](#3-sending-messages) ·
  [live updates and typing](#4-live-updates-and-typing) · [unread dots](#5-unread-dots) ·
  [mentions](#6-mentions) · [search](#7-search) · [room stats](#8-room-stats)
- When things break: [health bar](#9-health-bar) · [a database goes down](#10-a-database-goes-down) ·
  [databases can't sync](#11-the-databases-cant-reach-each-other) ·
  [a message can't be sent](#12-a-message-cant-be-sent)
- Reference: [dark mode](#13-dark-mode) · [how it fits together](#how-it-fits-together) ·
  [API calls](#which-api-call-does-what) · [what it doesn't do](#what-it-doesnt-do)

---

## The main screen

![The main screen](screenshots/02-room.png)

| Where           | What it is                                                                |
| --------------- | ------------------------------------------------------------------------- |
| Top left        | Health of the API and of each database                                    |
| Top right       | Whether live updates are connected, who you are, sign out                 |
| Left            | Your rooms, all rooms and your mentions, with a search box                |
| Above the chat  | Room name, the database you are reading from, message search, subscribers |
| Middle / bottom | The messages, and the box to write one                                    |

---

# Chatting

## 1. Sign in

![Sign in](screenshots/01-sign-in.png)

Type any name (up to 64 characters) and continue. There are no passwords: the name is your
identity, and anyone can use any name. We chose this in the proposal to keep the project about
distribution.

Your name also decides your **home database**. The API turns the name into a number and picks
db1, db2 or db3 from it. You always read and write there, so you always see your own messages
straight away.

## 2. Rooms

![All rooms, and creating a room](screenshots/03-all-rooms.png)

- **New room** creates a room and subscribes you to it. Names can be up to 100 characters, and two
  rooms can share a name.
- **My rooms** lists the rooms you are subscribed to. The most recently active room is on top,
  with a preview of its last message.
- **All rooms** lists every room, newest first.
- **Search rooms** matches any part of the name and ignores upper and lower case.

**Subscribing.** Anyone can read and post in any room. Subscribing means the room appears in My
rooms and its messages are pushed to you live. Posting in a room subscribes you automatically.

> A brand-new room can take a second or two to appear for someone on another database. If they
> open it too early, the page says "Room not found", keeps checking, and opens by itself.

## 3. Sending messages

`Enter` sends and `Shift` + `Enter` adds a new line. A message can be up to 4,000 characters.

- Your message shows up at once with "Sending…" until the API confirms it.
- If the connection fails, the app tries up to 4 times by itself.
- **A retry never creates a duplicate.** The browser gives each message an ID before the first try
  and sends the same ID every time. If the first try did get through, the API recognises the ID
  and returns the message it already has.
- Rooms open with the latest 50 messages. **Load older messages** brings in more.
- **Link to a message:** right-click a message's time and copy the link. Opening it scrolls to that
  message and lights it up.

## 4. Live updates and typing

![Dave is typing](screenshots/04-typing.png)

When **Realtime** is green in the top bar, new messages are pushed to your browser. On a laptop
they arrive in about 30 ms.

When someone types, a bubble with three dots appears where their message will be. It goes away
when the message arrives, or 5 seconds after they stop. Typing is never saved to a database,
because it means nothing a few seconds later.

**If live updates stop,** the label changes to **Reconnecting**. The app checks for new messages
every 2 seconds instead and reconnects by itself. Nothing is lost.

**How it works:** the API saves the message, then announces it on Redis. The realtime gateway
hears it, works out which connected users are subscribed to that room, and pushes it to them.

**Try it:** open the same room as `alice` and `dave`, subscribe both, and type as dave.

## 5. Unread dots

![Unread dots and the Mentions count](screenshots/05-unread-and-badge.png)

A room in My rooms turns bold with a dot when it has a message you haven't seen. Opening the room
clears it. What you have seen is remembered in your browser, so another browser starts fresh.

## 6. Mentions

![The Mentions tab](screenshots/06-mentions.png)

Write `@alice` in a message to mention alice. It is highlighted in the chat, and:

- The **Mentions** tab lists every message that mentions you, in the rooms you are subscribed to.
  Clicking one opens the room at that message.
- The number on the tab counts mentions that arrived while you were looking at something else. It
  clears when you open the tab.

Upper and lower case don't matter. `@alice` does not match `@alicex` or an email like `x@alice`.

## 7. Search

![Searching messages in a room](screenshots/07-search.png)

The magnifying glass searches the messages in the open room. Matches are highlighted, newest
first. Clicking one jumps to it in the chat, even if it is far back (up to about 2,000 messages).

## 8. Room stats

![Room stats](screenshots/08-room-stats.png)

Click the subscribers button to see how many messages and subscribers the room has, when the last
message was sent, and who is subscribed.

---

# When things break

This is what the project is about: the chat stays usable while parts of it are down.

## 9. Health bar

The top left shows the API and db1, db2 and db3, checked every 3 seconds. Green is up, red is down.

The small label above the chat, such as `db3 v1.3.59`, shows which database you are reading from
and your place in its list of changes. The app uses it to ask "what arrived after this?".

## 10. A database goes down

![db3 is down and the chat still works](screenshots/10-database-down.png)

Here db3 is down. It is alice's home database, yet alice can still read and send. The API moved
alice to db1, and the blue note says so. When db3 returns, alice moves back.

- The first request after a failure can take up to 2 seconds while the API gives up on the
  database. After that it is fast again.
- Messages that had not been copied off db3 yet are missing until it comes back. They are not lost.
- The chat stops only if **all three** databases are down.

**Try it:** open a room as alice, then run:

```
make db-stop N=3
make db-start N=3
```

## 11. The databases can't reach each other

![A message that arrived late](screenshots/09-arrived-late.png)

This is a network partition. Every database is up, but they can't copy changes to each other.
Everyone can still chat, and each database keeps its own messages until the connection is back.

Then the missing messages arrive. They go where they belong in time, not at the bottom, so it
would be easy to miss them. The app marks them in orange with **Arrived late**.

**Try it:** open the same room as `alice` and `dave`. Stop the gateway first, because live pushes
don't go through database sync and would deliver the message anyway.

```
docker compose -f api/docker-compose.yml stop gateway
make sync-stop
```

Send a message as dave, wait 3 seconds, send one as alice, then reconnect:

```
make sync-start
docker compose -f api/docker-compose.yml start gateway
```

> With the gateway running, subscribers see new messages live even during a partition. If they
> reload the page, a message can disappear until sync catches up.

## 12. A message can't be sent

![A message that was not sent](screenshots/11-not-sent.png)

If the API itself can't be reached, the app says so and keeps trying to reconnect. After 4 failed
tries a message turns red with a **Retry** button. The text is kept, and retrying can't send it
twice. Don't reload the page before retrying, because an unsent message lives only in that tab.

**Try it:**

```
docker compose -f api/docker-compose.yml stop api
docker compose -f api/docker-compose.yml start api
```

## 13. Dark mode

![Dark mode](screenshots/12-dark.png)

The app follows your computer's light or dark setting. It works on phones too.

---

# Reference

## How it fits together

```mermaid
flowchart LR
  B[Browser] -->|requests| W[Frontend<br>Next.js]
  W --> A[Chat API<br>Go]
  A -->|read and write| D[(db1, db2, db3<br>synced every second)]
  A -->|new message, typing| R[Redis]
  R --> G[Realtime gateway<br>Go]
  G -->|live push| B
  G -->|who is subscribed?| D
```

| Part                       | Folder                                    |
| -------------------------- | ----------------------------------------- |
| Frontend                   | `web/`                                    |
| Chat API                   | `api/`                                    |
| Realtime gateway           | `api/cmd/gateway`, `api/internal/gateway` |
| Database schema            | `db/`                                     |
| Sync workers               | `syncer/`                                 |
| Partition and seed scripts | `scripts/`                                |

## Which API call does what

| Feature                             | Call                                                   |
| ----------------------------------- | ------------------------------------------------------ |
| Create a room, list or search rooms | `POST /rooms`, `GET /rooms?q=`                         |
| My rooms                            | `GET /me/rooms`                                        |
| Send a message                      | `POST /rooms/{id}/messages`                            |
| Read or search messages             | `GET /rooms/{id}/messages`, with `?q=`                 |
| Catch up on what you missed         | `GET /rooms/{id}/messages?since=`                      |
| Link to one message                 | `GET /rooms/{id}/messages/{messageId}`                 |
| Subscribe, unsubscribe              | `PUT` or `DELETE /rooms/{id}/subscription`             |
| Who is subscribed, room stats       | `GET /rooms/{id}/subscribers`, `GET /rooms/{id}/stats` |
| Mentions                            | `GET /me/mentions`                                     |
| Typing                              | `POST /rooms/{id}/typing`                              |
| Live updates                        | `GET /ws` (the gateway)                                |
| Health bar                          | `GET /healthz`                                         |

Every field and error is in [`design/api_doc.yaml`](../design/api_doc.yaml).

## What it doesn't do

- No passwords: anyone can use any name.
- No editing or deleting messages or rooms.
- No "who is online" list, files or images.
