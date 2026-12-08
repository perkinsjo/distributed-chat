"use client";

// Oldest at the top, newest at the bottom. Sticks to the bottom while you are there, keeps
// your place when older messages load above, and marks late arrivals. Each row describes
// itself with data-* attributes (mine, grouped, status, late); globals.css §6 styles them.

import { Fragment, useEffect, useLayoutEffect, useRef } from "react";
import Link from "next/link";
import type { Typist } from "@/hooks/useTyping";
import type { Item } from "@/lib/timeline";
import { formatDay, formatDuration, formatTime } from "@/lib/format";
import { Avatar } from "./Avatar";
import { AlertIcon, ClockIcon, MessageIcon, RetryIcon } from "./icons";
import MessageText from "./MessageText";
import State from "./State";

type Props = {
  me: string;
  items: Item[];
  typing: Typist[];
  focus?: { id: string }; // scroll to this message; a new object scrolls again
  hasOlder: boolean;
  loadingOlder: boolean;
  onLoadOlder: () => void;
  onRetry: (id: string) => void;
};

const GROUP_MS = 5 * 60_000;
const MAX_TYPING = 3; // typing bubbles shown at once

const sameDay = (a: Typist, b: Typist) =>
  formatDay(a.created_at) === formatDay(b.created_at);

// Does m continue the sender's previous message, without a name and avatar of its own?
const continues = (before: Item | undefined, m: Item | Typist) =>
  !!before &&
  sameDay(before, m) &&
  before.sender === m.sender &&
  !("lateByMs" in m && m.lateByMs) &&
  !before.lateByMs &&
  new Date(m.created_at).getTime() - new Date(before.created_at).getTime() <
    GROUP_MS;

export default function MessageList({
  me,
  items,
  typing,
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
      atBottom.current ||
      (last !== p.last && items[items.length - 1]?.sender === me)
    ) {
      el.scrollTop = el.scrollHeight; // new message or typing bubble at the bottom
    }
    prev.current = { first, last, height: el.scrollHeight };
  }, [items, typing, me]);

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

  const empty = items.length === 0 && typing.length === 0;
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

  if (empty) {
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
          return (
            <Fragment key={m.id}>
              {!(before && sameDay(before, m)) && (
                <div className="day">
                  <span>{formatDay(m.created_at)}</span>
                </div>
              )}
              <MessageRow
                m={m}
                me={me}
                grouped={continues(before, m)}
                mine={m.sender === me}
                onRetry={onRetry}
              />
            </Fragment>
          );
        })}

        <div role="status">
          {typing.slice(0, MAX_TYPING).map((t, i) => (
            <TypingRow
              key={t.sender}
              name={t.sender}
              grouped={i === 0 && continues(items[items.length - 1], t)}
            />
          ))}
        </div>
      </div>
    </div>
  );
}

// Looks like the message it is about to become, with three dots for its text.
function TypingRow({ name, grouped }: { name: string; grouped: boolean }) {
  return (
    <div className="msg" data-typing data-grouped={grouped}>
      <div className="msg__avatar">{!grouped && <Avatar name={name} />}</div>
      <div className="msg__body">
        {!grouped && (
          <div className="msg__head">
            <span className="msg__sender">{name}</span>
          </div>
        )}
        <div className="bubble">
          <div className="dots" role="img" aria-label={`${name} is typing`}>
            <span />
            <span />
            <span />
          </div>
        </div>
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
