"use client";

// App-wide state for a signed-in user: who they are, a counter that tells the sidebar to
// reload its room lists, and the optional realtime socket fanned out to whoever listens.

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { WS_URL, connectRealtime, type RealtimeEvent } from "@/lib/realtime";

type Listener = (e: RealtimeEvent) => void;

type ChatState = {
  user: string;
  roomsVersion: number;
  reloadRooms: () => void;
  realtime: "off" | "connecting" | "live";
  onRealtime: (l: Listener) => () => void;
};

const ChatContext = createContext<ChatState | null>(null);

export function useChat(): ChatState {
  const ctx = useContext(ChatContext);
  if (!ctx) throw new Error("useChat must be used inside <ChatProvider>");
  return ctx;
}

export function ChatProvider({
  user,
  children,
}: {
  user: string;
  children: React.ReactNode;
}) {
  const [roomsVersion, setRoomsVersion] = useState(0);
  const [connected, setConnected] = useState(false);
  const listeners = useRef(new Set<Listener>());

  const reloadRooms = useCallback(() => setRoomsVersion((v) => v + 1), []);

  const onRealtime = useCallback((l: Listener) => {
    listeners.current.add(l);
    return () => {
      listeners.current.delete(l);
    };
  }, []);

  useEffect(() => {
    if (!WS_URL || !user) return;
    return connectRealtime(
      user,
      (e) => listeners.current.forEach((l) => l(e)),
      setConnected,
    );
  }, [user]);

  const realtime: ChatState["realtime"] = !WS_URL
    ? "off"
    : connected
      ? "live"
      : "connecting";

  const value = useMemo(
    () => ({ user, roomsVersion, reloadRooms, realtime, onRealtime }),
    [user, roomsVersion, reloadRooms, realtime, onRealtime],
  );
  return <ChatContext.Provider value={value}>{children}</ChatContext.Provider>;
}
