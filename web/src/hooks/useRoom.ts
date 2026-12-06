"use client";

// One room's details, its subscribers, and the subscribe / unsubscribe toggle.

import { useCallback, useEffect, useState } from "react";
import {
  ApiError,
  api,
  describe,
  isAbort,
  sleep,
  withRetry,
  type Room,
} from "@/lib/api";
import { useChat } from "@/components/ChatProvider";

const SUBSCRIBERS_REFRESH_MS = 15_000;
const REOPEN_MS = 3000;

export function useRoom(roomId: string, refreshKey?: string) {
  const { user, reloadRooms } = useChat();
  const [room, setRoom] = useState<Room>();
  const [subscribers, setSubscribers] = useState<string[]>([]);
  const [subscribed, setSubscribed] = useState<boolean>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();

  // GET /rooms/{id}. Keeps retrying a 404, because a room created on another node may not
  // have synced here yet, and 5xx / no answer, because the API may be coming back.
  useEffect(() => {
    const ctrl = new AbortController();
    const retryIf = (e: ApiError) => e.status === 404 || e.retryable;
    const load = async () => {
      for (;;) {
        try {
          const r = await withRetry(
            () => api.getRoom(user, roomId, ctrl.signal),
            { attempts: 5, baseMs: 500, retryIf, signal: ctrl.signal },
          );
          setRoom(r);
          setError(undefined);
          return;
        } catch (e) {
          if (isAbort(e)) return;
          setError(describe(e));
          if (!(e instanceof ApiError) || !retryIf(e)) return;
        }
        await sleep(REOPEN_MS, ctrl.signal);
      }
    };
    load().catch(() => {}); // only an abort during sleep() gets here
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
        setError(undefined); // the API answers again, so drop an old warning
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
