"use client";

// Enter sends, Shift+Enter adds a new line. Same limits as the API: 1-4000 characters, no
// control characters other than newline, tab and carriage return.

import { useState } from "react";
import { charCount } from "@/lib/format";
import { SendIcon } from "./icons";

const MAX = 4000;
const BAD_CONTROL = /(?![\n\t\r])\p{Cc}/u;

export default function Composer({
  roomName,
  onSend,
}: {
  roomName?: string;
  onSend: (body: string) => void;
}) {
  const [body, setBody] = useState("");
  const n = charCount(body);
  const valid = body.trim().length > 0 && n <= MAX && !BAD_CONTROL.test(body);

  const submit = () => {
    if (!valid) return;
    onSend(body);
    setBody("");
  };

  return (
    <div className="composer">
      <div className="composer__inner">
        <div className="composer__box">
          <textarea
            value={body}
            onChange={(e) => setBody(e.target.value)}
            onKeyDown={(e) => {
              if (
                e.key === "Enter" &&
                !e.shiftKey &&
                !e.nativeEvent.isComposing
              ) {
                e.preventDefault();
                submit();
              }
            }}
            rows={Math.min(6, Math.max(1, body.split("\n").length))}
            placeholder={roomName ? `Message #${roomName}` : "Message"}
            aria-label="Message"
            className="composer__input"
          />
          <button
            onClick={submit}
            disabled={!valid}
            className="composer__send"
            aria-label="Send"
            title="Send"
          >
            <SendIcon />
          </button>
        </div>
        <div className="composer__hint">
          <span className="composer__keys">
            <kbd>Enter</kbd> to send · <kbd>Shift</kbd> + <kbd>Enter</kbd> for a
            new line
          </span>
          {n > MAX * 0.9 && (
            <span className="composer__count" data-over={n > MAX}>
              {n}/{MAX}
            </span>
          )}
        </div>
      </div>
    </div>
  );
}
