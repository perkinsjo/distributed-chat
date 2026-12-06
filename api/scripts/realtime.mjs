// Checks the realtime gateway end to end: who gets pushed what. Needs the stack and Node 22+.
// Usage: node scripts/realtime.mjs [api_url] [ws_url]
const API = process.argv[2] ?? "http://localhost:8080";
const WS = process.argv[3] ?? "ws://localhost:8081/ws";
if (!globalThis.WebSocket) throw new Error("needs Node 22 or later");

let failed = 0;
let passed = 0;
const check = (label, ok) => {
  if (ok) passed++;
  else failed++;
  console.log(ok ? "  ok  " : "  FAIL", label);
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function uuid7() {
  const t = Date.now().toString(16).padStart(12, "0");
  const r = crypto.randomUUID(); // v4: keep its random part, change the version digit
  return `${t.slice(0, 8)}-${t.slice(8)}-7${r.slice(15)}`;
}

// Retries a 404: a room created on one database node takes a moment to sync to the others.
async function call(user, method, path, body) {
  for (let i = 0; ; i++) {
    const res = await fetch(API + path, {
      method,
      headers: { "X-User-ID": user, "Content-Type": "application/json" },
      body: body && JSON.stringify(body),
    });
    if (res.status !== 404 || i === 40) return res.status;
    await sleep(250);
  }
}

function connect(user) {
  const got = [];
  const ws = new WebSocket(`${WS}?user=${user}`);
  ws.onmessage = (e) => got.push(JSON.parse(e.data));
  return new Promise((resolve, reject) => {
    ws.onopen = () => resolve({ ws, got });
    ws.onerror = () => reject(new Error(`cannot connect to ${WS}`));
  });
}

const room = uuid7();
await call("alice", "POST", "/rooms", { id: room, name: "realtime check" });
await call("dave", "PUT", `/rooms/${room}/subscription`);

// Their home nodes are db3, db2 and db1, so pushes have to cross nodes.
const alice = await connect("alice");
const dave = await connect("dave");
const bob = await connect("bob");
const count = (c, id) =>
  c.got.filter((e) => e.type === "message.created" && e.message.id === id)
    .length;
const send = (user, id, body) =>
  call(user, "POST", `/rooms/${room}/messages`, { id, body });

const m1 = uuid7();
check("alice sends -> 201", (await send("alice", m1, "hello")) === 201);
await sleep(500);
check("dave (subscribed, other node) gets it once", count(dave, m1) === 1);
check("the sender gets it once too", count(alice, m1) === 1);
check("bob (not subscribed) gets nothing", count(bob, m1) === 0);

check("same send again -> 200", (await send("alice", m1, "hello")) === 200);
await sleep(500);
check("a retry pushes nothing", count(dave, m1) === 1);

const typing = (c) =>
  c.got.filter((e) => e.type === "typing" && e.user === "alice").length;
const typed = await call("alice", "POST", `/rooms/${room}/typing`);
check("alice types -> 204", typed === 204);
await sleep(500);
check("dave sees alice typing", typing(dave) === 1);
check("bob (not subscribed) does not", typing(bob) === 0);

const m2 = uuid7();
await call("bob", "PUT", `/rooms/${room}/subscription`);
await send("alice", m2, "welcome");
await sleep(500);
check(
  "bob gets the message sent right after subscribing",
  count(bob, m2) === 1,
);

const m3 = uuid7();
await call("dave", "DELETE", `/rooms/${room}/subscription`);
await send("alice", m3, "bye dave");
await sleep(500);
check("dave gets nothing after unsubscribing", count(dave, m3) === 0);

const res = await fetch(WS.replace(/^ws/, "http"));
check("no user -> 400", res.status === 400);

console.log(`\npassed: ${passed}  failed: ${failed}`);
process.exit(failed ? 1 : 0);
