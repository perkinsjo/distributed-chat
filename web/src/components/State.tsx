// A centered full-panel message: loading, empty, not found, error. No hooks, so server
// components (rooms/page.tsx) and client components can both use it.

import type { ReactNode } from "react";

export default function State({
  icon,
  title,
  children,
  loading = false,
}: {
  icon?: ReactNode;
  title?: string;
  children?: ReactNode;
  loading?: boolean;
}) {
  return (
    <div className="state" role={loading ? "status" : undefined}>
      {loading ? (
        <span className="spinner" aria-hidden="true" />
      ) : (
        icon && <span className="state__icon">{icon}</span>
      )}
      {title && <p className="state__title">{title}</p>}
      {children && <div className="state__text">{children}</div>}
    </div>
  );
}
