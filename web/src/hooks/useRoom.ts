"use client";

// One room's details, its subscribers, and the subscribe / unsubscribe toggle.

import { useCallback, useEffect, useState } from "react";
import {
  ApiError,
  api,
  describe,
  isAbort,
  withRetry,
  type Room,
} from "@/lib/api";
import { useChat } from "@/components/ChatProvider";

const SUBSCRIBERS_REFRESH_MS = 15_000;

export function useRoom(roomId: string, refreshKey?: string) {
  const { user, reloadRooms } = useChat();
  const [room, setRoom] = useState<Room>();
  const [subscribers, setSubscribers] = useState<string[]>([]);
  const [subscribed, setSubscribed] = useState<boolean>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();

  // GET /rooms/{id}. Retries a 404 for a few seconds, as the spec asks, because a room
  // created moments ago on another node may not have synced here yet.
  useEffect(() => {
    const ctrl = new AbortController();
    withRetry(() => api.getRoom(user, roomId, ctrl.signal), {
      attempts: 5,
      baseMs: 500,
      retryIf: (e: ApiError) => e.status === 404 || e.retryable,
      signal: ctrl.signal,
    })
      .then(setRoom)
      .catch((e) => {
        if (!isAbort(e)) setError(describe(e));
      });
    return () => ctrl.abort();
  }, [roomId, user]);

  // GET /rooms/{id}/subscribers now, every 15 s, and whenever refreshKey changes (a new
  // message, or reads moved to another DB node). "Am I subscribed?" is answered from this
  // list, since the API has no per-user subscription read.
  useEffect(() => {
    const ctrl = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const load = async () => {
      try {
        const list = await api.listSubscribers(user, roomId, ctrl.signal);
        setSubscribers(list);
        setSubscribed(list.includes(user));
      } catch (e) {
        if (isAbort(e)) return;
      }
      timer = setTimeout(load, SUBSCRIBERS_REFRESH_MS);
    };
    load();
    return () => {
      ctrl.abort();
      clearTimeout(timer);
    };
  }, [roomId, user, refreshKey]);

  // PUT or DELETE /rooms/{id}/subscription. Both are idempotent, so retrying is safe.
  const toggle = useCallback(async () => {
    const next = !subscribed;
    setBusy(true);
    try {
      await withRetry(
        () =>
          next ? api.subscribe(user, roomId) : api.unsubscribe(user, roomId),
        {
          attempts: 4,
          baseMs: 500,
          retryIf: (e: ApiError) => e.retryable,
        },
      );
      setSubscribed(next);
      setSubscribers((s) =>
        next ? [...new Set([...s, user])].sort() : s.filter((u) => u !== user),
      );
      reloadRooms();
    } catch (e) {
      setError(describe(e));
    } finally {
      setBusy(false);
    }
  }, [subscribed, user, roomId, reloadRooms]);

  // Sending a message subscribes the sender in the same transaction (spec), so mirror it.
  const markSubscribed = useCallback(() => {
    if (subscribed) return;
    setSubscribed(true);
    setSubscribers((s) => [...new Set([...s, user])].sort());
    reloadRooms();
  }, [subscribed, user, reloadRooms]);

  return { room, subscribers, subscribed, busy, error, toggle, markSubscribed };
}
