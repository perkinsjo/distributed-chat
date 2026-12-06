// A message body with its @mentions styled; the ones that mean you stand out.

import { splitMentions } from "@/lib/mentions";

export default function MessageText({
  body,
  me,
}: {
  body: string;
  me: string;
}) {
  return splitMentions(body, me).map((part, i) =>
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
