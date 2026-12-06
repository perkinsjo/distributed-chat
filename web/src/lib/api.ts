// Typed client for the Chat API (design/api_doc.yaml). The browser calls /api/..., which
// the route handler in app/api/[...path]/route.ts forwards to API_URL. The browser and the
// API never talk directly, so the API needs no CORS.

export type Room = {
  id: string;
  name: string;
  created_by: string;
  created_at: string;
};

export type Message = {
  id: string;
  room_id: string;
  sender: string;
  body: string;
  created_at: string;
};

export type RoomStats = {
  room: Room;
  message_count: number;
  subscriber_count: number;
  last_message: Message | null;
};

export type RoomList = { rooms: Room[]; has_more: boolean };

export type InboxEntry = { room: Room; last_message: Message | null };

export type InboxList = { rooms: InboxEntry[]; has_more: boolean };

export type Mention = { room: Room; message: Message };

export type MentionList = { mentions: Mention[]; has_more: boolean };

export type MessageList = {
  messages: Message[];
  has_more: boolean;
  sync_token?: string;
};

export type Health = {
  status: string;
  draining: boolean;
  db_nodes: Record<string, string>;
};

export type ErrorCode =
  | "invalid_request"
  | "missing_identity"
  | "invalid_cursor"
  | "room_not_found"
  | "message_not_found"
  | "id_conflict"
  | "sync_token_expired"
  | "unavailable"
  | "internal"
  | "api_unreachable" // from our proxy (502), not the API
  | "network"; // no response at all (the Next.js server is down)

export class ApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly code: ErrorCode,
    message: string,
  ) {
    super(message);
    this.name = "ApiError";
  }

  get retryable(): boolean {
    return this.status === 0 || this.status >= 500;
  }
}

type Query = Record<string, string | number | boolean | undefined>;

async function call<T>(
  user: string | null,
  method: string,
  path: string,
  opts: { query?: Query; body?: unknown; signal?: AbortSignal } = {},
): Promise<{ status: number; data: T }> {
  const params = new URLSearchParams();
  if (user) params.set("user", user);
  for (const [k, v] of Object.entries(opts.query ?? {})) {
    if (v !== undefined && v !== "") params.set(k, String(v));
  }
  const qs = params.toString();

  let res: Response;
  try {
    res = await fetch(`/api${path}${qs ? `?${qs}` : ""}`, {
      method,
      headers:
        opts.body === undefined
          ? undefined
          : { "Content-Type": "application/json" },
      body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
      signal: opts.signal,
      cache: "no-store",
    });
  } catch (err) {
    if (err instanceof DOMException && err.name === "AbortError") throw err;
    throw new ApiError(0, "network", "Cannot reach the server");
  }

  if (res.status === 204) return { status: 204, data: undefined as T };

  const text = await res.text();
  let json: unknown = undefined;
  try {
    json = text ? JSON.parse(text) : undefined;
  } catch {}

  if (!res.ok) {
    const e = (
      json as { error?: { code?: ErrorCode; message?: string } } | undefined
    )?.error;
    throw new ApiError(
      res.status,
      e?.code ?? "internal",
      e?.message ?? `HTTP ${res.status}`,
    );
  }
  return { status: res.status, data: json as T };
}

export const api = {
  listRooms: (
    user: string,
    q: { q?: string; subscribed?: boolean; limit?: number; before?: string },
    signal?: AbortSignal,
  ) =>
    call<RoomList>(user, "GET", "/rooms", { query: q, signal }).then(
      (r) => r.data,
    ),

  inbox: (
    user: string,
    q: { q?: string; limit?: number; before?: string },
    signal?: AbortSignal,
  ) =>
    call<InboxList>(user, "GET", "/me/rooms", { query: q, signal }).then(
      (r) => r.data,
    ),

  mentions: (
    user: string,
    q: { q?: string; limit?: number; before?: string },
    signal?: AbortSignal,
  ) =>
    call<MentionList>(user, "GET", "/me/mentions", { query: q, signal }).then(
      (r) => r.data,
    ),

  createRoom: (user: string, room: { id: string; name: string }) =>
    call<Room>(user, "POST", "/rooms", { body: room }).then((r) => r.data),

  getRoom: (user: string, roomId: string, signal?: AbortSignal) =>
    call<Room>(user, "GET", `/rooms/${roomId}`, { signal }).then((r) => r.data),

  roomStats: (user: string, roomId: string, signal?: AbortSignal) =>
    call<RoomStats>(user, "GET", `/rooms/${roomId}/stats`, { signal }).then(
      (r) => r.data,
    ),

  listMessages: (
    user: string,
    roomId: string,
    q: {
      q?: string;
      limit?: number;
      before?: string;
      after?: string;
      since?: string;
    },
    signal?: AbortSignal,
  ) =>
    call<MessageList>(user, "GET", `/rooms/${roomId}/messages`, {
      query: q,
      signal,
    }).then((r) => r.data),

  getMessage: (
    user: string,
    roomId: string,
    id: string,
    signal?: AbortSignal,
  ) =>
    call<Message>(user, "GET", `/rooms/${roomId}/messages/${id}`, {
      signal,
    }).then((r) => r.data),

  sendMessage: (
    user: string,
    roomId: string,
    msg: { id: string; body: string },
  ) =>
    call<Message>(user, "POST", `/rooms/${roomId}/messages`, {
      body: msg,
    }).then((r) => r.data),

  typing: (user: string, roomId: string) =>
    call<void>(user, "POST", `/rooms/${roomId}/typing`).then(() => undefined),

  subscribe: (user: string, roomId: string) =>
    call<void>(user, "PUT", `/rooms/${roomId}/subscription`).then(
      () => undefined,
    ),

  unsubscribe: (user: string, roomId: string) =>
    call<void>(user, "DELETE", `/rooms/${roomId}/subscription`).then(
      () => undefined,
    ),

  listSubscribers: (user: string, roomId: string, signal?: AbortSignal) =>
    call<{ subscribers: string[] }>(
      user,
      "GET",
      `/rooms/${roomId}/subscribers`,
      { signal },
    ).then((r) => r.data.subscribers),

  health: async (signal?: AbortSignal): Promise<Health | null> => {
    try {
      const res = await fetch("/api/healthz", { cache: "no-store", signal });
      return (await res.json()) as Health;
    } catch {
      return null;
    }
  },
};

export function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) return reject(signal.reason);
    const t = setTimeout(resolve, ms);
    signal?.addEventListener(
      "abort",
      () => {
        clearTimeout(t);
        reject(signal.reason);
      },
      { once: true },
    );
  });
}

export async function withRetry<T>(
  fn: () => Promise<T>,
  opts: {
    attempts: number;
    baseMs: number;
    retryIf: (e: ApiError) => boolean;
    signal?: AbortSignal;
  },
): Promise<T> {
  for (let i = 1; ; i++) {
    try {
      return await fn();
    } catch (e) {
      if (!(e instanceof ApiError) || i >= opts.attempts || !opts.retryIf(e))
        throw e;
      await sleep(opts.baseMs * 2 ** (i - 1), opts.signal);
    }
  }
}

export function isAbort(e: unknown): boolean {
  return e instanceof DOMException && e.name === "AbortError";
}

export function describe(e: unknown): string {
  if (e instanceof ApiError) {
    switch (e.code) {
      case "network":
        return "Cannot reach the server.";
      case "api_unreachable":
        return "Cannot reach the chat API.";
      case "unavailable":
        return "No database node is reachable right now.";
      case "room_not_found":
        return "Room not found. If it was just created, it may still be syncing.";
      case "message_not_found":
        return "That message isn't here. If it was just sent, it may still be syncing.";
      default:
        return e.message;
    }
  }
  return e instanceof Error ? e.message : String(e);
}
