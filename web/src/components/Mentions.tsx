"use client";

// "Mentions": GET /me/mentions, messages with "@you" in your rooms, newest first. Only polled
// while this tab is open, because the API has to search the text of every room you are in.

import { useEffect, useState } from "react";
import Link from "next/link";
import { api, describe, isAbort, type Mention } from "@/lib/api";
import { formatShort } from "@/lib/format";
import { Avatar } from "./Avatar";
import { useChat } from "./ChatProvider";
import MessageText from "./MessageText";
import RoomNav from "./RoomNav";

const PAGE = 20;
const REFRESH_MS = 10_000;

function merge(a: Mention[], b: Mention[]): Mention[] {
  const byId = new Map([...a, ...b].map((m) => [m.message.id, m]));
  return [...byId.values()].sort((x, y) =>
    x.message.id < y.message.id ? 1 : -1,
  );
}

export default function Mentions({
  q,
  activeId,
  onNavigate,
}: {
  q: string;
  activeId?: string;
  onNavigate: () => void;
}) {
  const { user, roomsVersion } = useChat();
  const [mentions, setMentions] = useState<Mention[]>([]);
  const [hasMore, setHasMore] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string>();

  useEffect(() => {
    const ctrl = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const load = async (replace: boolean) => {
      try {
        const page = await api.mentions(user, { q, limit: PAGE }, ctrl.signal);
        setMentions((cur) =>
          replace ? page.mentions : merge(cur, page.mentions),
        );
        if (replace) setHasMore(page.has_more);
        setError(undefined);
      } catch (e) {
        if (isAbort(e)) return;
        setError(describe(e));
      }
      setLoaded(true);
      timer = setTimeout(() => load(false), REFRESH_MS);
    };
    load(true);
    return () => {
      ctrl.abort();
      clearTimeout(timer);
    };
  }, [user, q, roomsVersion]);

  const loadMore = async () => {
    setLoadingMore(true);
    try {
      const before = mentions[mentions.length - 1].message.id;
      const page = await api.mentions(user, { q, limit: PAGE, before });
      setMentions((cur) => merge(cur, page.mentions));
      setHasMore(page.has_more);
    } catch (e) {
      setError(describe(e));
    } finally {
      setLoadingMore(false);
    }
  };

  return (
    <RoomNav
      label="Mentions"
      loaded={loaded}
      error={error}
      empty={
        mentions.length
          ? undefined
          : q
            ? `No match for “${q}” in your mentions.`
            : `Messages with @${user} in your rooms show up here.`
      }
      hasMore={hasMore}
      loadingMore={loadingMore}
      onLoadMore={loadMore}
    >
      {mentions.map(({ room, message: m }) => (
        <li key={m.id}>
          <Link
            href={`/rooms/${room.id}?m=${m.id}`}
            className="room-link mention-link"
            prefetch={false}
            replace={room.id === activeId}
            scroll={false}
            onClick={onNavigate}
          >
            <Avatar name={m.sender} size="sm" />
            <span className="room-link__text">
              <span className="room-link__name">{m.sender}</span>
              <span className="room-link__meta">#{room.name}</span>
              <span className="mention-link__body">
                <MessageText body={m.body} me={user} />
              </span>
            </span>
            <span className="room-link__side">
              <time dateTime={m.created_at}>{formatShort(m.created_at)}</time>
            </span>
          </Link>
        </li>
      ))}
    </RoomNav>
  );
}
