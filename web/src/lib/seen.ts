"use client";

// The newest message you have seen in each room, kept in this browser (localStorage). IDs are
// UUIDv7, so "last message ID > seen ID" means the room has something new.

import { useMemo, useSyncExternalStore } from "react";

type Seen = Record<string, string | undefined>; // room ID -> message ID

const key = (user: string) => `chat.seen.${user}`;
const listeners = new Set<() => void>();

function subscribe(cb: () => void) {
  listeners.add(cb);
  window.addEventListener("storage", cb); // other tabs
  return () => {
    listeners.delete(cb);
    window.removeEventListener("storage", cb);
  };
}

function parse(raw: string | null): Seen {
  try {
    return (JSON.parse(raw ?? "{}") as Seen) ?? {};
  } catch {
    return {};
  }
}

export function useSeen(user: string): Seen {
  const raw = useSyncExternalStore(
    subscribe,
    () => localStorage.getItem(key(user)),
    () => null,
  );
  return useMemo(() => parse(raw), [raw]);
}

export function markSeen(user: string, roomId: string, messageId: string) {
  const seen = parse(localStorage.getItem(key(user)));
  if ((seen[roomId] ?? "") >= messageId) return;
  localStorage.setItem(
    key(user),
    JSON.stringify({ ...seen, [roomId]: messageId }),
  );
  listeners.forEach((l) => l());
}
