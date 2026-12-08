"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  ApiError,
  api,
  describe,
  isAbort,
  sleep,
  withRetry,
  type Message,
  type MessageList,
} from "@/lib/api";
import {
  addPending,
  markFailed,
  markPending,
  mergeMessages,
  newestSentId,
  tokenNode,
  type Item,
} from "@/lib/timeline";
import { uuidv7 } from "@/lib/uuid";
import { useChat } from "@/components/ChatProvider";

const PAGE = 50; // first page and each "load older" page
const CATCH_UP = 100; // since= page size (API maximum)
const POLL_MS = 2000; // since= poll while no realtime socket is live
const POLL_LIVE_MS = 10_000; // slower gap-filling poll while this room's messages are pushed
const POLL_HIDDEN_MS = 10_000; // background tab
const GAP_FILL_PAGES = 5; // after a 410, how far back to page to close the gap
const JUMP_PAGES = 20; // how far back a message link may load: 20 pages of 100
const REOPEN_MS = 3000; // pause before trying again to open a room that didn't load

export type Phase = "loading" | "ready" | "not_found" | "error";

export function useMessages(
  roomId: string,
  opts: { onSent: () => void; isSubscribed: () => boolean },
) {
  const { user, realtime, onRealtime } = useChat();

  const [items, setItems] = useState<Item[]>([]);
  const [phase, setPhase] = useState<Phase>("loading");
  const [error, setError] = useState<string>();
  const [olderCursor, setOlderCursor] = useState<string>();
  const [hasOlder, setHasOlder] = useState(false);
  const [loadingOlder, setLoadingOlder] = useState(false);
  const [syncToken, setSyncToken] = useState<string>();
  const [syncError, setSyncError] = useState<string>();
  const [notice, setNotice] = useState<string>();

  const itemsRef = useRef<Item[]>([]);
  const olderCursorRef = useRef<string>(undefined);
  const realtimeRef = useRef(realtime);
  const optsRef = useRef(opts);
  useEffect(() => {
    itemsRef.current = items;
    olderCursorRef.current = olderCursor;
    realtimeRef.current = realtime;
    optsRef.current = opts;
  });

  useEffect(() => {
    const ctrl = new AbortController();
    const signal = ctrl.signal;
    let token: string | undefined;

    const setToken = (t: string | undefined) => {
      token = t;
      setSyncToken(t);
    };

    const resync = async () => {
      const oldNode = tokenNode(token);
      const first = await api.listMessages(
        user,
        roomId,
        { limit: PAGE },
        signal,
      );
      const known = newestSentId(itemsRef.current);
      const got: Message[] = [...first.messages];
      let more = first.has_more;
      for (let i = 1; more && known && i < GAP_FILL_PAGES; i++) {
        const oldest = got[got.length - 1]?.id;
        if (!oldest || oldest <= known) break;
        const p = await api.listMessages(
          user,
          roomId,
          { limit: PAGE, before: oldest },
          signal,
        );
        got.push(...p.messages);
        more = p.has_more;
      }
      setItems((cur) => mergeMessages(cur, got, { detectLate: true }));
      setToken(first.sync_token);
      setNotice(
        `Sync token from db${oldNode} is not valid on db${tokenNode(first.sync_token)}: this user's reads ` +
          `moved to another DB node (failover or failback). Re-listed the room and continued from there.`,
      );
    };

    // First page. After a few quick tries the page says what's wrong, but keeps trying:
    // the room may still be syncing to this node, or the API may be coming back.
    const openRoom = async (): Promise<MessageList | undefined> => {
      const retryIf = (e: ApiError) => e.status === 404 || e.retryable;
      for (;;) {
        try {
          return await withRetry(
            () => api.listMessages(user, roomId, { limit: PAGE }, signal),
            { attempts: 5, baseMs: 500, retryIf, signal },
          );
        } catch (e) {
          if (isAbort(e)) return undefined;
          setPhase(
            e instanceof ApiError && e.status === 404 ? "not_found" : "error",
          );
          setError(describe(e));
          if (!(e instanceof ApiError) || !retryIf(e)) return undefined;
        }
        await sleep(REOPEN_MS, signal);
      }
    };

    const run = async () => {
      const first = await openRoom();
      if (!first) return;
      setItems((cur) => mergeMessages(cur, first.messages));
      setOlderCursor(first.messages[first.messages.length - 1]?.id);
      setHasOlder(first.has_more);
      setToken(first.sync_token);
      setPhase("ready");

      while (!signal.aborted) {
        const wait = document.hidden
          ? POLL_HIDDEN_MS
          : realtimeRef.current === "live" && optsRef.current.isSubscribed()
            ? POLL_LIVE_MS
            : POLL_MS;
        await sleep(wait, signal);
        try {
          if (!token) {
            await resync();
            continue;
          }
          let more = true;
          while (more) {
            const r = await api.listMessages(
              user,
              roomId,
              { since: token, limit: CATCH_UP },
              signal,
            );
            setItems((cur) =>
              mergeMessages(cur, r.messages, { detectLate: true }),
            );
            setToken(r.sync_token);
            more = r.has_more;
          }
          setSyncError(undefined);
        } catch (e) {
          if (isAbort(e)) return;
          if (e instanceof ApiError && e.code === "sync_token_expired") {
            try {
              await resync();
              setSyncError(undefined);
            } catch (e2) {
              if (isAbort(e2)) return;
              setSyncError(describe(e2));
            }
          } else {
            setSyncError(describe(e));
          }
        }
      }
    };

    run().catch((e) => {
      if (!isAbort(e)) setSyncError(describe(e));
    });
    return () => ctrl.abort();
  }, [roomId, user]);

  useEffect(
    () =>
      onRealtime((e) => {
        if (e.type === "message.created" && e.message.room_id === roomId)
          setItems((cur) =>
            mergeMessages(cur, [e.message], { detectLate: true }),
          );
      }),
    [roomId, onRealtime],
  );

  const loadOlder = useCallback(async () => {
    if (!olderCursor || loadingOlder) return;
    setLoadingOlder(true);
    try {
      const p = await api.listMessages(user, roomId, {
        limit: PAGE,
        before: olderCursor,
      });
      setItems((cur) => mergeMessages(cur, p.messages));
      if (p.messages.length)
        setOlderCursor(p.messages[p.messages.length - 1].id);
      setHasOlder(p.has_more);
    } catch (e) {
      setSyncError(describe(e));
    } finally {
      setLoadingOlder(false);
    }
  }, [olderCursor, loadingOlder, user, roomId]);

  // Make sure message `id` is in the list, so the view can scroll to it. Fetches the message
  // itself first (so a bad link doesn't page through the whole room), then the pages between
  // it and the oldest one shown, so the timeline has no gap.
  const reveal = useCallback(
    async (id: string, signal: AbortSignal): Promise<boolean> => {
      if (itemsRef.current.some((m) => m.id === id)) return true;
      try {
        const got = [
          await withRetry(() => api.getMessage(user, roomId, id, signal), {
            attempts: 4,
            baseMs: 500,
            retryIf: (e: ApiError) => e.status === 404 || e.retryable,
            signal,
          }),
        ];
        let before = olderCursorRef.current;
        let more: boolean | undefined;
        for (let i = 0; before && before > id && more !== false; i++) {
          if (i === JUMP_PAGES) {
            setNotice("That message is too far back to jump to.");
            return false;
          }
          const p = await api.listMessages(
            user,
            roomId,
            { limit: CATCH_UP, before },
            signal,
          );
          got.push(...p.messages);
          before = p.messages[p.messages.length - 1]?.id ?? before;
          more = p.has_more;
        }
        setItems((cur) => mergeMessages(cur, got));
        if (more !== undefined) {
          setOlderCursor(before);
          setHasOlder(more);
        }
        return true;
      } catch (e) {
        if (!isAbort(e)) setNotice(describe(e));
        return false;
      }
    },
    [user, roomId],
  );

  const deliver = useCallback(
    async (id: string, body: string) => {
      try {
        const m = await withRetry(
          () => api.sendMessage(user, roomId, { id, body }),
          {
            attempts: 4,
            baseMs: 500,
            retryIf: (e: ApiError) => e.retryable || e.status === 404,
          },
        );
        setItems((cur) => mergeMessages(cur, [m]));
        optsRef.current.onSent();
      } catch (e) {
        setItems((cur) => markFailed(cur, id, describe(e)));
      }
    },
    [user, roomId],
  );

  const send = useCallback(
    (body: string) => {
      const id = uuidv7();
      const local: Message = {
        id,
        room_id: roomId,
        sender: user,
        body,
        created_at: new Date().toISOString(),
      };
      setItems((cur) => addPending(cur, local));
      return deliver(id, body);
    },
    [deliver, roomId, user],
  );

  const retry = useCallback(
    (id: string) => {
      const m = itemsRef.current.find((x) => x.id === id);
      if (!m || m.status !== "failed") return;
      setItems((cur) => markPending(cur, id));
      return deliver(id, m.body);
    },
    [deliver],
  );

  return {
    items,
    phase,
    error,
    hasOlder,
    loadingOlder,
    loadOlder,
    reveal,
    send,
    retry,
    syncToken,
    syncError,
    notice,
    dismissNotice: () => setNotice(undefined),
  };
}
