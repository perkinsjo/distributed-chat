"use client";

// "My rooms": GET /me/rooms, most recently active first, each with its last message and a dot
// when that message is newer than what you have seen.

import { useEffect, useState } from "react";
import Link from "next/link";
import {
  api,
  describe,
  isAbort,
  type InboxEntry,
  type InboxList,
  type Message,
} from "@/lib/api";
import { formatShort } from "@/lib/format";
import { useSeen } from "@/lib/seen";
import { useChat } from "./ChatProvider";
import { HashIcon } from "./icons";
import RoomNav from "./RoomNav";

const PAGE = 50;
const REFRESH_MS = 5000;

// What the API sorts and pages by: the last message, or the room itself while it is empty.
const activity = (e: InboxEntry) => e.last_message?.id ?? e.room.id;

const byActivity = (a: InboxEntry, b: InboxEntry) =>
  activity(a) < activity(b) ? 1 : -1;

// Use m as its room's preview, unless the room already has a newer one.
function withMessage(e: InboxEntry, m?: Message | null): InboxEntry {
  return m && m.room_id === e.room.id && m.id > (e.last_message?.id ?? "")
    ? { ...e, last_message: m }
    : e;
}

// Put a fresh first page on top of the pages already loaded below it. A pushed message can
// be here before sync has brought it to the database we read from, so keep newer previews.
function refreshTop(cur: InboxList, top: InboxList): InboxList {
  const old = new Map(cur.rooms.map((e) => [e.room.id, e.last_message]));
  const rooms = top.rooms.map((e) => withMessage(e, old.get(e.room.id)));
  const end = top.rooms[top.rooms.length - 1];
  const ids = new Set(top.rooms.map((e) => e.room.id));
  const rest =
    top.has_more && end
      ? cur.rooms.filter(
          (e) => !ids.has(e.room.id) && activity(e) < activity(end),
        )
      : [];
  return {
    rooms: [...rooms, ...rest].sort(byActivity),
    has_more: rest.length ? cur.has_more : top.has_more,
  };
}

export default function Inbox({
  q,
  activeId,
  onNavigate,
}: {
  q: string;
  activeId?: string;
  onNavigate: () => void;
}) {
  const { user, roomsVersion, onRealtime } = useChat();
  const seen = useSeen(user);
  const [list, setList] = useState<InboxList>({ rooms: [], has_more: false });
  const [loaded, setLoaded] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string>();

  // Every 5 s, and right away when the open room shows a newer message (its seen ID moves),
  // so the preview and the order keep up with the chat even without realtime.
  const seenInOpenRoom = activeId && seen[activeId];
  useEffect(() => {
    const ctrl = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const load = async () => {
      try {
        const top = await api.inbox(user, { q, limit: PAGE }, ctrl.signal);
        setList((cur) => refreshTop(cur, top));
        setError(undefined);
      } catch (e) {
        if (isAbort(e)) return;
        setError(describe(e));
      }
      setLoaded(true);
      timer = setTimeout(load, REFRESH_MS);
    };
    load();
    return () => {
      ctrl.abort();
      clearTimeout(timer);
    };
  }, [user, q, roomsVersion, seenInOpenRoom]);

  useEffect(
    () =>
      onRealtime((ev) => {
        if (ev.type !== "message.created") return;
        setList((cur) => ({
          ...cur,
          rooms: cur.rooms
            .map((e) => withMessage(e, ev.message))
            .sort(byActivity),
        }));
      }),
    [onRealtime],
  );

  const loadMore = async () => {
    setLoadingMore(true);
    try {
      const before = activity(list.rooms[list.rooms.length - 1]);
      const page = await api.inbox(user, { q, limit: PAGE, before });
      setList((cur) => {
        const ids = new Set(cur.rooms.map((e) => e.room.id));
        const more = page.rooms.filter((e) => !ids.has(e.room.id));
        return { rooms: [...cur.rooms, ...more], has_more: page.has_more };
      });
    } catch (e) {
      setError(describe(e));
    } finally {
      setLoadingMore(false);
    }
  };

  return (
    <RoomNav
      label="My rooms"
      loaded={loaded}
      error={error}
      empty={
        list.rooms.length
          ? undefined
          : q
            ? `No match for “${q}” in your rooms. Try All rooms.`
            : "No rooms yet. Create one, or join one from All rooms."
      }
      hasMore={list.has_more}
      loadingMore={loadingMore}
      onLoadMore={loadMore}
    >
      {list.rooms.map(({ room, last_message: last }) => {
        const unread =
          !!last &&
          last.sender !== user &&
          room.id !== activeId &&
          last.id > (seen[room.id] ?? "");
        return (
          <li key={room.id}>
            <Link
              href={`/rooms/${room.id}`}
              className="room-link"
              aria-current={room.id === activeId ? "page" : undefined}
              data-unread={unread || undefined}
              onClick={onNavigate}
            >
              <span className="room-link__icon">
                <HashIcon />
              </span>
              <span className="room-link__text">
                <span className="room-link__name">{room.name}</span>
                <span className="room-link__meta">
                  {last
                    ? `${last.sender === user ? "You" : last.sender}: ${last.body}`
                    : "No messages yet"}
                </span>
              </span>
              <span className="room-link__side">
                <time dateTime={last?.created_at ?? room.created_at}>
                  {formatShort(last?.created_at ?? room.created_at)}
                </time>
                {unread && (
                  <span className="dot" role="img" aria-label="Unread" />
                )}
              </span>
            </Link>
          </li>
        );
      })}
    </RoomNav>
  );
}
