"use client";

// Who else is typing in this room. The API stores nothing, so someone goes away when their
// message arrives, or SHOW_MS after we last heard they were typing.

import { useEffect, useState } from "react";
import { useChat } from "@/components/ChatProvider";

const SHOW_MS = 5000; // longer than the composer's TYPING_MS, so the bubble doesn't flicker

export type Typist = { sender: string; created_at: string }; // created_at: when they started

export function useTyping(roomId: string): Typist[] {
  const { user, onRealtime } = useChat();
  const [typing, setTyping] = useState<Typist[]>([]);

  useEffect(() => {
    const timers = new Map<string, ReturnType<typeof setTimeout>>();
    const remove = (name: string) => {
      clearTimeout(timers.get(name));
      timers.delete(name);
      setTyping((cur) => cur.filter((t) => t.sender !== name));
    };
    const off = onRealtime((e) => {
      if (e.room_id !== roomId) return;
      if (e.type === "message.created") {
        remove(e.message.sender);
      } else if (e.user !== user) {
        const name = e.user;
        if (!timers.has(name)) {
          const created_at = new Date().toISOString();
          setTyping((cur) => [...cur, { sender: name, created_at }]);
        }
        clearTimeout(timers.get(name));
        timers.set(
          name,
          setTimeout(() => remove(name), SHOW_MS),
        );
      }
    });
    return () => {
      off();
      timers.forEach((t) => clearTimeout(t));
      setTyping([]);
    };
  }, [roomId, user, onRealtime]);

  return typing;
}
