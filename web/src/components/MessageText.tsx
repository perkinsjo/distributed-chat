// A message body with its @mentions styled; the ones that mean you stand out. Same rule as
// GET /me/mentions: "@name" in any case, with no letter, digit or _ right before or after.

import { escapeRegExp } from "@/lib/format";

const WORD = "[\\p{L}\\p{N}_]";

export default function MessageText({
  body,
  me,
}: {
  body: string;
  me: string;
}) {
  const mine = `@${escapeRegExp(me)}(?!${WORD})`;
  const anyone = `@${WORD}+(?:[.-]${WORD}+)*`;
  // Splitting on a captured group puts the mentions at the odd positions.
  return body
    .split(new RegExp(`(?<!${WORD})(${mine}|${anyone})`, "giu"))
    .map((part, i) =>
      i % 2 ? (
        <span
          key={i}
          className="mention"
          data-me={part.toLowerCase() === `@${me.toLowerCase()}` || undefined}
        >
          {part}
        </span>
      ) : (
        part
      ),
    );
}
