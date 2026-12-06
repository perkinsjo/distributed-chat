import type { Message } from "./api";
import { uuidv7Time } from "./uuid";

export type Status = "sent" | "pending" | "failed";

export type Item = Message & {
  status: Status;
  error?: string; // why a send failed
  lateByMs?: number; // set when the message arrived after messages with newer IDs
};

export const LATE_THRESHOLD_MS = 2000;

const byId = (a: { id: string }, b: { id: string }) =>
  a.id < b.id ? -1 : a.id > b.id ? 1 : 0;

export function newestSentId(items: Item[]): string | undefined {
  for (let i = items.length - 1; i >= 0; i--)
    if (items[i].status === "sent") return items[i].id;
  return undefined;
}

export function mergeMessages(
  current: Item[],
  incoming: Message[],
  opts: { detectLate: boolean } = { detectLate: false },
): Item[] {
  if (incoming.length === 0) return current;

  const byKey = new Map(current.map((m) => [m.id, m]));
  const newest = newestSentId(current);
  const newestTime = newest ? uuidv7Time(newest) : 0;

  for (const m of incoming) {
    const id = m.id.toLowerCase();
    const prev = byKey.get(id);
    if (prev?.status === "sent") continue;

    let lateByMs: number | undefined;
    if (opts.detectLate && !prev && newest) {
      const gap = newestTime - uuidv7Time(id);
      if (gap >= LATE_THRESHOLD_MS) lateByMs = gap;
    }
    byKey.set(id, { ...m, id, status: "sent", lateByMs });
  }
  return [...byKey.values()].sort(byId);
}

export function addPending(current: Item[], m: Message): Item[] {
  return [
    ...current.filter((x) => x.id !== m.id),
    { ...m, status: "pending" as const },
  ].sort(byId);
}

export function markFailed(current: Item[], id: string, error: string): Item[] {
  return current.map((m) =>
    m.id === id && m.status !== "sent"
      ? { ...m, status: "failed" as const, error }
      : m,
  );
}

export function markPending(current: Item[], id: string): Item[] {
  return current.map((m) =>
    m.id === id && m.status === "failed"
      ? { ...m, status: "pending" as const, error: undefined }
      : m,
  );
}

export function tokenNode(token: string | undefined): string | undefined {
  return token?.split(".")[1];
}
