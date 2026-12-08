// The same rule as GET /me/mentions: "@name" in any case, with no letter, digit or _ right
// before or after it.

import { escapeRegExp } from "./format";

const WORD = "[\\p{L}\\p{N}_]";
const isMe = (user: string) => `@${escapeRegExp(user)}(?!${WORD})`;

export function mentionsUser(body: string, user: string): boolean {
  return new RegExp(`(?<!${WORD})${isMe(user)}`, "iu").test(body);
}

// The body cut at its @mentions, which end up at the odd positions.
export function splitMentions(body: string, user: string): string[] {
  const anyone = `@${WORD}+(?:[.-]${WORD}+)*`;
  return body.split(new RegExp(`(?<!${WORD})(${isMe(user)}|${anyone})`, "giu"));
}
