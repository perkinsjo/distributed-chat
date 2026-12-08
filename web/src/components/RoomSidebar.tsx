"use client";

// Left column: the new-room form, the search box, and three lists: "My rooms" (Inbox.tsx),
// "All rooms" (GET /rooms, newest first, with "Load more" on the before= cursor) and
// "Mentions" (Mentions.tsx).

import { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useDebounced } from "@/hooks/useDebounced";
import { api, describe, isAbort, type Room } from "@/lib/api";
import { mentionsUser } from "@/lib/mentions";
import { useChat } from "./ChatProvider";
import CreateRoomForm from "./CreateRoomForm";
import { HashIcon } from "./icons";
import Inbox from "./Inbox";
import Mentions from "./Mentions";
import RoomNav from "./RoomNav";

const PAGE = 50;
const REFRESH_MS = 10_000;

const TABS = { mine: "My rooms", all: "All rooms", mentions: "Mentions" };

type Tab = keyof typeof TABS;

export default function RoomSidebar({
  onNavigate,
}: {
  onNavigate: () => void;
}) {
  const [tab, setTab] = useState<Tab>("mine");
  const [search, setSearch] = useState("");
  const q = useDebounced(search.trim());
  const { user, onRealtime } = useChat();
  const [newMentions, setNewMentions] = useState(0); // pushed since you last opened the tab
  const pathname = usePathname();
  const activeId = pathname.startsWith("/rooms/")
    ? pathname.split("/")[2]
    : undefined;

  useEffect(
    () =>
      onRealtime((e) => {
        if (e.type !== "message.created") return;
        const m = e.message;
        const looking = m.room_id === activeId && !document.hidden;
        if (m.sender !== user && !looking && mentionsUser(m.body, user))
          setNewMentions((n) => n + 1);
      }),
    [user, activeId, onRealtime],
  );

  return (
    <aside className="sidebar">
      <div className="sidebar__top">
        <CreateRoomForm
          onCreated={() => {
            setTab("mine");
            setSearch("");
            onNavigate();
          }}
        />
        <div className="segmented" role="tablist" aria-label="Room lists">
          {(Object.keys(TABS) as Tab[]).map((t) => (
            <button
              key={t}
              role="tab"
              aria-selected={tab === t}
              className="segmented__item"
              onClick={() => {
                setTab(t);
                if (t === "mentions" || tab === "mentions") setNewMentions(0);
              }}
            >
              {TABS[t]}
              {t === "mentions" && tab !== t && newMentions > 0 && (
                <span className="badge">{newMentions}</span>
              )}
            </button>
          ))}
        </div>
        <input
          type="search"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder={tab === "mentions" ? "Search mentions" : "Search rooms"}
          aria-label={tab === "mentions" ? "Search mentions" : "Search rooms"}
          maxLength={100}
          className="input"
        />
      </div>
      {tab === "mine" ? (
        <Inbox key={q} q={q} activeId={activeId} onNavigate={onNavigate} />
      ) : tab === "all" ? (
        <AllRooms key={q} q={q} activeId={activeId} onNavigate={onNavigate} />
      ) : (
        <Mentions key={q} q={q} activeId={activeId} onNavigate={onNavigate} />
      )}
    </aside>
  );
}

function mergeRooms(a: Room[], b: Room[]): Room[] {
  const m = new Map(a.map((r) => [r.id, r]));
  for (const r of b) m.set(r.id, r);
  return [...m.values()].sort((x, y) =>
    x.id < y.id ? 1 : x.id > y.id ? -1 : 0,
  );
}

function AllRooms({
  q,
  activeId,
  onNavigate,
}: {
  q: string;
  activeId?: string;
  onNavigate: () => void;
}) {
  const { user, roomsVersion } = useChat();
  const [rooms, setRooms] = useState<Room[]>([]);
  const [hasMore, setHasMore] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState<string>();

  useEffect(() => {
    const ctrl = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const load = async (replace: boolean) => {
      try {
        const page = await api.listRooms(user, { q, limit: PAGE }, ctrl.signal);
        setRooms((cur) => (replace ? page.rooms : mergeRooms(cur, page.rooms)));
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

  const loadMore = useCallback(async () => {
    const last = rooms[rooms.length - 1];
    if (!last) return;
    setLoadingMore(true);
    try {
      const page = await api.listRooms(user, {
        q,
        limit: PAGE,
        before: last.id,
      });
      setRooms((cur) => mergeRooms(cur, page.rooms));
      setHasMore(page.has_more);
    } catch (e) {
      setError(describe(e));
    } finally {
      setLoadingMore(false);
    }
  }, [rooms, user, q]);

  return (
    <RoomNav
      label="All rooms"
      loaded={loaded}
      error={error}
      empty={
        rooms.length ? undefined : q ? `No match for “${q}”.` : "No rooms yet."
      }
      hasMore={hasMore}
      loadingMore={loadingMore}
      onLoadMore={loadMore}
    >
      {rooms.map((r) => (
        <li key={r.id}>
          <Link
            href={`/rooms/${r.id}`}
            className="room-link"
            aria-current={r.id === activeId ? "page" : undefined}
            onClick={onNavigate}
          >
            <span className="room-link__icon">
              <HashIcon />
            </span>
            <span className="room-link__text">
              <span className="room-link__name">{r.name}</span>
              <span className="room-link__meta">by {r.created_by}</span>
            </span>
          </Link>
        </li>
      ))}
    </RoomNav>
  );
}
