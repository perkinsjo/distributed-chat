"use client";

// /rooms/[roomId]: header, message list, composer.

import { useMessages } from "@/hooks/useMessages";
import { useRoom } from "@/hooks/useRoom";
import { newestSentId } from "@/lib/timeline";
import { isUuidv7 } from "@/lib/uuid";
import { useChat } from "./ChatProvider";
import Composer from "./Composer";
import { AlertIcon, SearchIcon } from "./icons";
import MessageList from "./MessageList";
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
  const { user } = useChat();
  const msgs = useMessages(roomId, { onSent: () => room.markSubscribed() });
  const room = useRoom(
    roomId,
    `${newestSentId(msgs.items)}|${msgs.syncToken}`,
  );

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
        syncToken={msgs.syncToken}
        syncError={msgs.syncError ?? room.error}
        notice={msgs.notice}
        onDismissNotice={msgs.dismissNotice}
      />
      <MessageList
        me={user}
        items={msgs.items}
        hasOlder={msgs.hasOlder}
        loadingOlder={msgs.loadingOlder}
        onLoadOlder={msgs.loadOlder}
        onRetry={msgs.retry}
      />
      <Composer key={roomId} roomName={room.room?.name} onSend={msgs.send} />
    </div>
  );
}
