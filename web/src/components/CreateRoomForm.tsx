"use client";

// POST /rooms with a client-made UUIDv7. The ID is chosen once per name, so automatic
// retries (and a second click after a failure) resend the same ID: the API answers 200
// with the existing room instead of creating a second one.

import { useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { ApiError, api, describe, withRetry } from "@/lib/api";
import { charCount } from "@/lib/format";
import { uuidv7 } from "@/lib/uuid";
import { useChat } from "./ChatProvider";
import { PlusIcon } from "./icons";

export default function CreateRoomForm({
  onCreated,
}: {
  onCreated: () => void;
}) {
  const { user, reloadRooms } = useChat();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const pending = useRef<{ name: string; id: string } | null>(null);

  const n = charCount(name.trim());
  const valid = n >= 1 && n <= 100 && !/\p{Cc}/u.test(name);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!valid || busy) return;
    const trimmed = name.trim();
    if (pending.current?.name !== trimmed)
      pending.current = { name: trimmed, id: uuidv7() };
    const { id } = pending.current;

    setBusy(true);
    setError(undefined);
    try {
      const room = await withRetry(
        () => api.createRoom(user, { id, name: trimmed }),
        {
          attempts: 4,
          baseMs: 500,
          retryIf: (err: ApiError) => err.retryable,
        },
      );
      pending.current = null;
      setName("");
      setOpen(false);
      onCreated();
      reloadRooms();
      router.push(`/rooms/${room.id}`);
    } catch (err) {
      setError(describe(err));
    } finally {
      setBusy(false);
    }
  }

  if (!open) {
    return (
      <button
        onClick={() => setOpen(true)}
        className="btn btn--primary btn--block"
      >
        <PlusIcon />
        New room
      </button>
    );
  }

  return (
    <form onSubmit={submit} className="new-room">
      <input
        autoFocus
        value={name}
        onChange={(e) => setName(e.target.value)}
        onKeyDown={(e) => e.key === "Escape" && setOpen(false)}
        placeholder="Room name"
        aria-label="Room name"
        maxLength={200}
        className="input"
      />
      <div className="new-room__row">
        <button
          type="submit"
          disabled={!valid || busy}
          className="btn btn--primary btn--sm"
        >
          {busy ? "Creating…" : "Create"}
        </button>
        <button
          type="button"
          onClick={() => {
            setOpen(false);
            setError(undefined);
          }}
          className="btn btn--ghost btn--sm"
        >
          Cancel
        </button>
        <span className="new-room__count" data-over={n > 100}>
          {n}/100
        </span>
      </div>
      {error && <p className="field__error">{error}</p>}
    </form>
  );
}
