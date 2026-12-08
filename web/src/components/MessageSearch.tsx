"use client";

// Search panel beside the timeline: GET /rooms/{id}/messages?q=, newest first, with
// "Load more" on the before= cursor.

import { useEffect, useState } from "react";
import Link from "next/link";
import { useDebounced } from "@/hooks/useDebounced";
import { api, describe, isAbort, type Message } from "@/lib/api";
import { escapeRegExp, formatDay, formatTime } from "@/lib/format";
import { useChat } from "./ChatProvider";
import { CloseIcon } from "./icons";

const PAGE = 20;

export default function MessageSearch({
  roomId,
  onClose,
}: {
  roomId: string;
  onClose: () => void;
}) {
  const [text, setText] = useState("");
  const q = useDebounced(text.trim());

  // On small screens the panel covers the chat, so get out of the way.
  const onPick = () => {
    if (window.matchMedia("(max-width: 860px)").matches) onClose();
  };

  return (
    <aside
      className="search-panel"
      aria-label="Search messages"
      onKeyDown={(e) => e.key === "Escape" && onClose()}
    >
      <div className="search-panel__top">
        <input
          autoFocus
          type="search"
          value={text}
          onChange={(e) => setText(e.target.value)}
          placeholder="Search this room"
          aria-label="Search this room"
          maxLength={100}
          className="input"
        />
        <button
          className="icon-btn"
          aria-label="Close search"
          onClick={onClose}
        >
          <CloseIcon />
        </button>
      </div>
      {q ? (
        <Results key={q} roomId={roomId} q={q} onPick={onPick} />
      ) : (
        <p className="search-panel__note">Type to search the messages here.</p>
      )}
    </aside>
  );
}

function Results({
  roomId,
  q,
  onPick,
}: {
  roomId: string;
  q: string;
  onPick: () => void;
}) {
  const { user } = useChat();
  const [hits, setHits] = useState<Message[]>([]);
  const [hasMore, setHasMore] = useState(false);
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState<string>();

  useEffect(() => {
    const ctrl = new AbortController();
    const load = async () => {
      try {
        const page = await api.listMessages(
          user,
          roomId,
          { q, limit: PAGE },
          ctrl.signal,
        );
        setHits(page.messages);
        setHasMore(page.has_more);
        setError(undefined);
      } catch (e) {
        if (isAbort(e)) return;
        setError(describe(e));
      }
      setBusy(false);
    };
    load();
    return () => ctrl.abort();
  }, [user, roomId, q]);

  const loadMore = async () => {
    setBusy(true);
    try {
      const before = hits[hits.length - 1].id;
      const page = await api.listMessages(user, roomId, {
        q,
        before,
        limit: PAGE,
      });
      setHits((cur) => [...cur, ...page.messages]);
      setHasMore(page.has_more);
      setError(undefined);
    } catch (e) {
      setError(describe(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="search-panel__results">
      {error && <p className="room-list__error">{error}</p>}
      {!busy && !error && hits.length === 0 && (
        <p className="search-panel__note">No messages match “{q}”.</p>
      )}
      <ul>
        {hits.map((m) => (
          <li key={m.id}>
            <Link
              href={`/rooms/${roomId}?m=${m.id}`}
              className="hit"
              prefetch={false}
              replace
              scroll={false}
              onClick={onPick}
            >
              <span className="hit__head">
                <b>{m.sender === user ? "You" : m.sender}</b>
                <time dateTime={m.created_at}>
                  {formatDay(m.created_at)} {formatTime(m.created_at)}
                </time>
              </span>
              <span className="hit__body">
                <Highlight text={m.body} q={q} />
              </span>
            </Link>
          </li>
        ))}
      </ul>
      {hasMore && (
        <button
          className="btn btn--ghost btn--sm btn--block"
          disabled={busy}
          onClick={loadMore}
        >
          {busy ? "Loading…" : "Load more"}
        </button>
      )}
    </div>
  );
}

// Splitting on a captured group puts the matches at the odd positions.
function Highlight({ text, q }: { text: string; q: string }) {
  return text
    .split(new RegExp(`(${escapeRegExp(q)})`, "giu"))
    .map((part, i) => (i % 2 ? <mark key={i}>{part}</mark> : part));
}
