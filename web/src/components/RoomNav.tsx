"use client";

// The scrolling list in the sidebar: skeletons, error, empty text, rows, "Load more".
// Inbox (My rooms) and AllRooms fill it.

import type { ReactNode } from "react";
import { HashIcon } from "./icons";

export default function RoomNav({
  label,
  loaded,
  error,
  empty,
  hasMore,
  loadingMore,
  onLoadMore,
  children,
}: {
  label: string;
  loaded: boolean;
  error?: string;
  empty?: string; // shown instead of rows
  hasMore: boolean;
  loadingMore: boolean;
  onLoadMore: () => void;
  children: ReactNode;
}) {
  return (
    <nav className="room-list" aria-label={label}>
      {!loaded && <Skeletons />}
      {error && <p className="room-list__error">{error}</p>}
      {loaded && empty && !error && (
        <div className="state">
          <span className="state__icon">
            <HashIcon />
          </span>
          <p className="state__text">{empty}</p>
        </div>
      )}
      <ul>{children}</ul>
      {hasMore && (
        <div className="room-list__more">
          <button
            onClick={onLoadMore}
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
