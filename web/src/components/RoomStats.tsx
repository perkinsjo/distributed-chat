"use client";

// GET /rooms/{id}/stats, shown in the room header's popover. Loads when the popover opens
// and again whenever refreshKey changes (the sync token, so every new message).

import { useEffect, useState } from "react";
import Link from "next/link";
import { api, describe, isAbort, type RoomStats as Stats } from "@/lib/api";
import { formatDay, formatTime } from "@/lib/format";
import { useChat } from "./ChatProvider";

export default function RoomStats({
  roomId,
  refreshKey,
  onPick,
}: {
  roomId: string;
  refreshKey?: string;
  onPick: () => void;
}) {
  const { user } = useChat();
  const [stats, setStats] = useState<Stats>();
  const [error, setError] = useState<string>();

  useEffect(() => {
    const ctrl = new AbortController();
    const load = async () => {
      try {
        setStats(await api.roomStats(user, roomId, ctrl.signal));
        setError(undefined);
      } catch (e) {
        if (!isAbort(e)) setError(describe(e));
      }
    };
    load();
    return () => ctrl.abort();
  }, [user, roomId, refreshKey]);

  if (error) return <p className="popover__empty">{error}</p>;
  const last = stats?.last_message;
  return (
    <dl className="stats">
      <dt>Messages</dt>
      <dd>{stats?.message_count.toLocaleString() ?? "…"}</dd>
      <dt>Subscribers</dt>
      <dd>{stats?.subscriber_count.toLocaleString() ?? "…"}</dd>
      <dt>Last message</dt>
      <dd>
        {last ? (
          <Link
            href={`/rooms/${roomId}?m=${last.id}`}
            className="link-btn"
            prefetch={false}
            replace
            scroll={false}
            onClick={onPick}
          >
            {formatDay(last.created_at)} {formatTime(last.created_at)}
          </Link>
        ) : stats ? (
          "None yet"
        ) : (
          "…"
        )}
      </dd>
    </dl>
  );
}
