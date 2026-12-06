// A round initial badge in a color derived from the name.

import type { CSSProperties } from "react";
import { initials, userHue } from "@/lib/format";

type Size = "xs" | "sm" | "md";

export function Avatar({ name, size = "md" }: { name: string; size?: Size }) {
  return (
    <span
      className={`avatar avatar--${size}`}
      style={{ "--hue": userHue(name) } as CSSProperties}
      title={name}
    >
      {initials(name)}
    </span>
  );
}

export function AvatarStack({
  names,
  max = 3,
}: {
  names: string[];
  max?: number;
}) {
  if (names.length === 0) return null;
  return (
    <span className="avatar-stack">
      {names.slice(0, max).map((n) => (
        <Avatar key={n} name={n} size="xs" />
      ))}
    </span>
  );
}
