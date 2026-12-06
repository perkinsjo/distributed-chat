"use client";

// Oldest at the top, newest at the bottom. Sticks to the bottom while you are there, keeps
// your place when older messages load above, and marks late arrivals. Each row describes
// itself with data-* attributes (mine, grouped, status, late); globals.css §6 styles them.

import { Fragment, useEffect, useLayoutEffect, useRef } from "react";
import Link from "next/link";
import type { Item } from "@/lib/timeline";
import { formatDay, formatDuration, formatTime } from "@/lib/format";
import { Avatar } from "./Avatar";
import { AlertIcon, ClockIcon, MessageIcon, RetryIcon } from "./icons";
import MessageText from "./MessageText";
import State from "./State";

type Props = {
  me: string;
  items: Item[];
  focus?: { id: string }; // scroll to this message; a new object scrolls again
  hasOlder: boolean;
  loadingOlder: boolean;
  onLoadOlder: () => void;
  onRetry: (id: string) => void;
};

const GROUP_MS = 5 * 60_000;

export default function MessageList({
  me,
  items,
  focus,
  hasOlder,
  loadingOlder,
  onLoadOlder,
  onRetry,
}: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const atBottom = useRef(true);
  const prev = useRef({ first: "", last: "", height: 0 });

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const first = items[0]?.id ?? "";
    const last = items[items.length - 1]?.id ?? "";
    const p = prev.current;

    if (p.first && first !== p.first && last === p.last) {
      el.scrollTop += el.scrollHeight - p.height;
    } else if (
      last !== p.last &&
      (atBottom.current || items[items.length - 1]?.sender === me)
    ) {
      el.scrollTop = el.scrollHeight; // new message at the bottom
    }
    prev.current = { first, last, height: el.scrollHeight };
  }, [items, me]);

  // After the effect above, so it wins over "stay at the bottom".
  useLayoutEffect(() => {
    if (!focus) return;
    const row = ref.current?.querySelector(`[data-message-id="${focus.id}"]`);
    if (!row) return;
    atBottom.current = false;
    row.scrollIntoView({ block: "center" });
    row.animate(
      [
        {
          backgroundColor: "color-mix(in srgb, var(--accent) 28%, transparent)",
        },
        { backgroundColor: "transparent" },
      ],
      2500,
    );
  }, [focus]);

  const empty = items.length === 0;
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const ro = new ResizeObserver(() => {
      if (atBottom.current) el.scrollTop = el.scrollHeight;
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, [empty]);

  const onScroll = () => {
    const el = ref.current;
    if (el)
      atBottom.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80;
  };

  if (items.length === 0) {
    return (
      <State icon={<MessageIcon />} title="No messages yet">
        Say hi! Messages in this room show up here for everyone.
      </State>
    );
  }

  return (
    <div ref={ref} onScroll={onScroll} className="timeline">
      <div className="timeline__inner">
        {hasOlder && (
          <div className="timeline__older">
            <button
              onClick={onLoadOlder}
              disabled={loadingOlder}
              className="btn btn--secondary btn--sm"
            >
              {loadingOlder ? "Loading…" : "Load older messages"}
            </button>
          </div>
        )}

        {items.map((m, i) => {
          const before = items[i - 1];
          const newDay =
            !before || formatDay(before.created_at) !== formatDay(m.created_at);
          const grouped =
            !newDay &&
            before.sender === m.sender &&
            !m.lateByMs &&
            !before.lateByMs &&
            new Date(m.created_at).getTime() -
              new Date(before.created_at).getTime() <
              GROUP_MS;

          return (
            <Fragment key={m.id}>
              {newDay && (
                <div className="day">
                  <span>{formatDay(m.created_at)}</span>
                </div>
              )}
              <MessageRow
                m={m}
                me={me}
                grouped={grouped}
                mine={m.sender === me}
                onRetry={onRetry}
              />
            </Fragment>
          );
        })}
      </div>
    </div>
  );
}

function MessageRow({
  m,
  me,
  grouped,
  mine,
  onRetry,
}: {
  m: Item;
  me: string;
  grouped: boolean;
  mine: boolean;
  onRetry: (id: string) => void;
}) {
  const late = m.lateByMs !== undefined;
  return (
    <div
      className="msg"
      data-message-id={m.id}
      data-mine={mine}
      data-grouped={grouped}
      data-status={m.status}
      data-late={late || undefined}
    >
      {!mine && (
        <div className="msg__avatar">
          {!grouped && <Avatar name={m.sender} />}
        </div>
      )}
      <div className="msg__body">
        {!grouped && (
          <div className="msg__head">
            <span className="msg__sender">{mine ? "You" : m.sender}</span>
            <Link
              href={`/rooms/${m.room_id}?m=${m.id}`}
              className="msg__time"
              title="Link to this message"
              prefetch={false}
              replace
              scroll={false}
            >
              <time dateTime={m.created_at}>{formatTime(m.created_at)}</time>
            </Link>
          </div>
        )}
        <div className="bubble" title={formatTime(m.created_at)}>
          <MessageText body={m.body} me={me} />
        </div>
        {late && (
          <p
            className="msg__note msg__note--late"
            title="Its ID is older than messages already shown: it reached this DB node late (partition heal, sync lag, or a slow client clock)"
          >
            <ClockIcon />
            Arrived late · {formatDuration(m.lateByMs!)} after newer messages
          </p>
        )}
        {m.status === "pending" && (
          <p className="msg__note">
            <ClockIcon />
            Sending…
          </p>
        )}
        {m.status === "failed" && (
          <p className="msg__note msg__note--bad">
            <AlertIcon />
            Not sent: {m.error}{" "}
            <button onClick={() => onRetry(m.id)} className="link-btn">
              <RetryIcon />
              Retry
            </button>
          </p>
        )}
      </div>
    </div>
  );
}
