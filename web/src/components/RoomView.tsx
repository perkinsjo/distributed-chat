"use client";

// /rooms/[roomId]: header, message list, composer.

import { useEffect, useState } from "react";
import { useSearchParams } from "next/navigation";
import { useMessages } from "@/hooks/useMessages";
import { useRoom } from "@/hooks/useRoom";
import { useTyping } from "@/hooks/useTyping";
import { api } from "@/lib/api";
import { markSeen } from "@/lib/seen";
import { newestSentId } from "@/lib/timeline";
import { isUuidv7 } from "@/lib/uuid";
import { useChat } from "./ChatProvider";
import Composer from "./Composer";
import { AlertIcon, SearchIcon } from "./icons";
import MessageList from "./MessageList";
import MessageSearch from "./MessageSearch";
import RoomHeader from "./RoomHeader";
import State from "./State";

export default function RoomView({ roomId }: { roomId: string }) {
  const { user } = useChat();
  if (!user) return <State loading>Loading…</State>;
  if (!isUuidv7(roomId)) {
    return (
      <State icon={<SearchIcon />} title="Not a room link">
        Room IDs are UUIDv7s. Pick a room from the list instead.
      </State>
    );
  }
  return <Room roomId={roomId.toLowerCase()} />;
}

function Room({ roomId }: { roomId: string }) {
  const { user, realtime } = useChat();
  const typing = useTyping(roomId);
  const [searching, setSearching] = useState(false);
  const msgs = useMessages(roomId, {
    onSent: () => room.markSubscribed(),
    isSubscribed: () => room.subscribed === true, // only subscribers get pushes
  });
  const room = useRoom(
    roomId,
    `${newestSentId(msgs.items)}|${msgs.syncToken}`,
  );

  // While this tab is in front, everything in the open room counts as seen.
  const newest = newestSentId(msgs.items);
  useEffect(() => {
    if (!newest) return;
    const mark = () => {
      if (!document.hidden) markSeen(user, roomId, newest);
    };
    mark();
    document.addEventListener("visibilitychange", mark);
    return () => document.removeEventListener("visibilitychange", mark);
  }, [user, roomId, newest]);

  // /rooms/{id}?m={messageId}: scroll to that message, then drop ?m= from the address, so
  // following the same link a second time works too.
  const target = useSearchParams().get("m")?.toLowerCase();
  const [focus, setFocus] = useState<{ id: string }>();
  const { phase, reveal } = msgs;
  useEffect(() => {
    if (!target || phase !== "ready") return;
    const ctrl = new AbortController();
    const jump = async () => {
      const found = isUuidv7(target) && (await reveal(target, ctrl.signal));
      if (ctrl.signal.aborted) return;
      if (found) setFocus({ id: target });
      window.history.replaceState(null, "", `/rooms/${roomId}`);
    };
    jump();
    return () => ctrl.abort();
  }, [target, phase, reveal, roomId]);

  if (msgs.phase === "loading") return <State loading>Loading room…</State>;
  if (msgs.phase === "not_found") {
    return (
      <State icon={<SearchIcon />} title="Room not found">
        If someone just created it, it may still be syncing to this database
        node. This page keeps checking and opens the room when it arrives.
      </State>
    );
  }
  if (msgs.phase === "error") {
    return (
      <State icon={<AlertIcon />} title="Could not load this room">
        {msgs.error} Retrying…
      </State>
    );
  }

  return (
    <div className="room">
      <RoomHeader
        room={room.room}
        subscribers={room.subscribers}
        subscribed={room.subscribed}
        busy={room.busy}
        onToggle={room.toggle}
        searching={searching}
        onToggleSearch={() => setSearching((v) => !v)}
        syncToken={msgs.syncToken}
        syncError={msgs.syncError ?? room.error}
        notice={msgs.notice}
        onDismissNotice={msgs.dismissNotice}
      />
      <div className="room__body">
        <div className="room__chat">
          <MessageList
            me={user}
            items={msgs.items}
            typing={typing}
            focus={focus}
            hasOlder={msgs.hasOlder}
            loadingOlder={msgs.loadingOlder}
            onLoadOlder={msgs.loadOlder}
            onRetry={msgs.retry}
          />
          <Composer
            key={roomId}
            roomName={room.room?.name}
            onTyping={() => {
              if (realtime !== "off") api.typing(user, roomId).catch(() => {});
            }}
            onSend={msgs.send}
          />
        </div>
        {searching && (
          <MessageSearch roomId={roomId} onClose={() => setSearching(false)} />
        )}
      </div>
    </div>
  );
}
