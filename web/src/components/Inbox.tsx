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

// Put a fresh first page on top of the pages already loaded below it.
function refreshTop(cur: InboxList, top: InboxList): InboxList {
  const end = top.rooms[top.rooms.length - 1];
  if (!top.has_more || !end) return top;
  const ids = new Set(top.rooms.map((e) => e.room.id));
  const rest = cur.rooms.filter(
    (e) => !ids.has(e.room.id) && activity(e) < activity(end),
  );
  return {
    rooms: [...top.rooms, ...rest],
    has_more: rest.length ? cur.has_more : true,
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
  const { user, roomsVersion } = useChat();
  const seen = useSeen(user);
  const [list, setList] = useState<InboxList>({ rooms: [], has_more: false });
  const [loaded, setLoaded] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string>();

  // Every 5 s, and right away when the open room shows a newer message (its seen ID moves),
  // so the preview and the order keep up with the chat.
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
