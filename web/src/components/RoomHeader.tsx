"use client";

import { useEffect, useRef, useState } from "react";
import type { Room } from "@/lib/api";
import { formatDay, formatTime } from "@/lib/format";
import { tokenNode } from "@/lib/timeline";
import { Avatar, AvatarStack } from "./Avatar";
import {
  AlertIcon,
  CheckIcon,
  CloseIcon,
  DatabaseIcon,
  InfoIcon,
  PlusIcon,
  SearchIcon,
} from "./icons";
import RoomStats from "./RoomStats";

type Props = {
  room?: Room;
  subscribers: string[];
  subscribed?: boolean;
  busy: boolean;
  onToggle: () => void;
  searching: boolean;
  onToggleSearch: () => void;
  syncToken?: string;
  syncError?: string;
  notice?: string;
  onDismissNotice: () => void;
};

export default function RoomHeader(p: Props) {
  const [showSubs, setShowSubs] = useState(false);
  const anchor = useRef<HTMLDivElement>(null);
  const node = tokenNode(p.syncToken);

  useEffect(() => {
    if (!showSubs) return;
    const onDown = (e: MouseEvent) => {
      if (!anchor.current?.contains(e.target as Node)) setShowSubs(false);
    };
    const onKey = (e: KeyboardEvent) =>
      e.key === "Escape" && setShowSubs(false);
    document.addEventListener("mousedown", onDown);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onDown);
      document.removeEventListener("keydown", onKey);
    };
  }, [showSubs]);

  const count = p.subscribers.length;

  return (
    <>
      <div className="room-header">
        <div className="room-header__main">
          <div className="room-header__title">
            <span className="room-header__hash">#</span>
            <h1>{p.room?.name ?? "…"}</h1>
          </div>
          {p.room && (
            <p className="room-header__meta">
              created by {p.room.created_by} · {formatDay(p.room.created_at)}{" "}
              {formatTime(p.room.created_at)}
            </p>
          )}
        </div>

        <div className="room-header__actions">
          {node && (
            <span
              className="chip"
              data-sync-token={p.syncToken}
              title="The DB node this room is read from, and the sync_token the next ?since= poll sends"
            >
              <DatabaseIcon />
              <b>db{node}</b>
              {p.syncToken}
            </span>
          )}

          <button
            className="icon-btn"
            aria-label="Search messages"
            aria-pressed={p.searching}
            title="Search messages"
            onClick={p.onToggleSearch}
          >
            <SearchIcon />
          </button>

          <div className="popover-anchor" ref={anchor}>
            <button
              className="btn btn--ghost"
              aria-expanded={showSubs}
              onClick={() => setShowSubs((v) => !v)}
            >
              <AvatarStack names={p.subscribers} />
              <span>
                {count}
                <span className="subs__label">
                  {" "}
                  subscriber{count === 1 ? "" : "s"}
                </span>
              </span>
            </button>
            {showSubs && (
              <div className="popover" role="dialog" aria-label="Room details">
                <p className="popover__title">Room stats</p>
                {p.room && (
                  <RoomStats
                    roomId={p.room.id}
                    refreshKey={p.syncToken}
                    onPick={() => setShowSubs(false)}
                  />
                )}
                <p className="popover__title">Subscribers</p>
                {count === 0 && <p className="popover__empty">Nobody yet</p>}
                <ul>
                  {p.subscribers.map((u) => (
                    <li key={u} className="popover__item">
                      <Avatar name={u} size="xs" />
                      {u}
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>

          {p.subscribed !== undefined && (
            <button
              onClick={p.onToggle}
              disabled={p.busy}
              title={
                p.subscribed
                  ? "Unsubscribing stops realtime pushes. You can still read and post; posting subscribes you again."
                  : "Subscribe to get this room's messages pushed to you"
              }
              className={
                p.subscribed ? "btn btn--secondary" : "btn btn--primary"
              }
            >
              {p.subscribed ? <CheckIcon /> : <PlusIcon />}
              {p.subscribed ? "Unsubscribe" : "Subscribe"}
            </button>
          )}
        </div>
      </div>

      {p.syncError && (
        <div className="banner" data-tone="warn" role="status">
          <AlertIcon />
          <span className="banner__text">{p.syncError} Retrying…</span>
        </div>
      )}
      {p.notice && (
        <div className="banner" data-tone="info" role="status">
          <InfoIcon />
          <span className="banner__text">{p.notice}</span>
          <button
            onClick={p.onDismissNotice}
            className="banner__close"
            aria-label="Dismiss"
          >
            <CloseIcon />
          </button>
        </div>
      )}
    </>
  );
}
