"use client";

import type { Message } from "./api";

// The gateway's address: ws://host:port/ws, or just /ws when it is on the same host as this
// app (the ALB on AWS). Empty = no realtime, the app polls instead.
export const WS_URL = process.env.NEXT_PUBLIC_WS_URL ?? "";

export type RealtimeEvent =
  | { type: "message.created"; room_id: string; message: Message }
  | { type: "typing"; room_id: string; user: string };

export function connectRealtime(
  user: string,
  onEvent: (e: RealtimeEvent) => void,
  onState: (connected: boolean) => void,
): () => void {
  let ws: WebSocket | null = null;
  let stopped = false;
  let delay = 1000;
  let timer: ReturnType<typeof setTimeout> | undefined;

  const open = () => {
    if (stopped) return;
    const url = new URL(WS_URL, window.location.href);
    url.protocol = url.protocol.replace("http", "ws"); // also https -> wss
    url.searchParams.set("user", user);
    ws = new WebSocket(url);
    ws.onopen = () => {
      delay = 1000;
      onState(true);
    };
    ws.onmessage = (ev) => {
      try {
        const e = JSON.parse(String(ev.data)) as RealtimeEvent;
        if (e.type === "message.created" || e.type === "typing") onEvent(e);
      } catch {}
    };
    ws.onclose = () => {
      if (stopped) return;
      onState(false);
      timer = setTimeout(open, delay);
      delay = Math.min(delay * 2, 30_000);
    };
    ws.onerror = () => ws?.close();
  };

  open();
  return () => {
    stopped = true;
    clearTimeout(timer);
    onState(false);
    ws?.close();
  };
}
