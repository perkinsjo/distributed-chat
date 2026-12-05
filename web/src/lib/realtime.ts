"use client";

import type { Message } from "./api";

export const WS_URL = process.env.NEXT_PUBLIC_WS_URL ?? "";

type RealtimeEvent = { type: "message.created"; message: Message };

export function connectRealtime(
  user: string,
  onMessage: (m: Message) => void,
  onState: (connected: boolean) => void,
): () => void {
  let ws: WebSocket | null = null;
  let stopped = false;
  let delay = 1000;
  let timer: ReturnType<typeof setTimeout> | undefined;

  const open = () => {
    if (stopped) return;
    const url = `${WS_URL}${WS_URL.includes("?") ? "&" : "?"}user=${encodeURIComponent(user)}`;
    ws = new WebSocket(url);
    ws.onopen = () => {
      delay = 1000;
      onState(true);
    };
    ws.onmessage = (ev) => {
      try {
        const e = JSON.parse(String(ev.data)) as RealtimeEvent;
        if (e.type === "message.created" && e.message?.id) onMessage(e.message);
      } catch {}
    };
    ws.onclose = () => {
      onState(false);
      if (stopped) return;
      timer = setTimeout(open, delay);
      delay = Math.min(delay * 2, 30_000);
    };
    ws.onerror = () => ws?.close();
  };

  open();
  return () => {
    stopped = true;
    clearTimeout(timer);
    ws?.close();
  };
}
