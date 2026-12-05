"use client";

// Left column: "My rooms" (GET /rooms?subscribed=true) and "All rooms" (GET /rooms), newest
// first, with "Load more" on the before= cursor, plus the new-room form.

import { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { api, describe, isAbort, type Room } from "@/lib/api";
import { useChat } from "./ChatProvider";
import CreateRoomForm from "./CreateRoomForm";
import { HashIcon } from "./icons";

const PAGE = 50;
const REFRESH_MS = 10_000;

type Tab = "mine" | "all";

export default function RoomSidebar({
  onNavigate,
}: {
  onNavigate: () => void;
}) {
  const [tab, setTab] = useState<Tab>("mine");
  const pathname = usePathname();
  const activeId = pathname.startsWith("/rooms/")
    ? pathname.split("/")[2]
    : undefined;

  return (
    <aside className="sidebar">
      <div className="sidebar__top">
        <CreateRoomForm
          onCreated={() => {
            setTab("mine");
            onNavigate();
          }}
        />
        <div className="segmented" role="tablist" aria-label="Room lists">
          {(["mine", "all"] as const).map((t) => (
            <button
              key={t}
              role="tab"
              aria-selected={tab === t}
              className="segmented__item"
              onClick={() => setTab(t)}
            >
              {t === "mine" ? "My rooms" : "All rooms"}
            </button>
          ))}
        </div>
      </div>
      <RoomList
        key={tab}
        subscribed={tab === "mine"}
        activeId={activeId}
        onNavigate={onNavigate}
      />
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

function RoomList({
  subscribed,
  activeId,
  onNavigate,
}: {
  subscribed: boolean;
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
        const page = await api.listRooms(
          user,
          { subscribed, limit: PAGE },
          ctrl.signal,
        );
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
  }, [user, subscribed, roomsVersion]);

  const loadMore = useCallback(async () => {
    const last = rooms[rooms.length - 1];
    if (!last) return;
    setLoadingMore(true);
    try {
      const page = await api.listRooms(user, {
        subscribed,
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
  }, [rooms, user, subscribed]);

  return (
    <nav
      className="room-list"
      aria-label={subscribed ? "My rooms" : "All rooms"}
    >
      {!loaded && <Skeletons />}
      {error && <p className="room-list__error">{error}</p>}
      {loaded && rooms.length === 0 && !error && (
        <div className="state">
          <span className="state__icon">
            <HashIcon />
          </span>
          <p className="state__text">
            {subscribed
              ? "No rooms yet. Create one, or join one from All rooms."
              : "No rooms yet."}
          </p>
        </div>
      )}
      <ul>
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
      </ul>
      {hasMore && (
        <div className="room-list__more">
          <button
            onClick={loadMore}
            disabled={loadingMore}
            className="btn btn--ghost btn--sm btn--block"
          >
            {loadingMore ? "Loading…" : "Load more"}
          </button>
        </div>
      )}
    </nav>
  );
}

function Skeletons() {
  return (
    <div aria-hidden="true">
      {[0, 1, 2, 3].map((i) => (
        <div key={i} className="skeleton">
          <span className="skeleton__box" />
          <span className="skeleton__lines">
            <span className="skeleton__line" />
            <span className="skeleton__line" />
          </span>
        </div>
      ))}
    </div>
  );
}
