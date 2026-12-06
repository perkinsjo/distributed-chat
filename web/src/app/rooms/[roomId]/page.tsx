import { Suspense } from "react";
import RoomView from "@/components/RoomView";
import State from "@/components/State";

// cacheComponents: the room ID is only known at request time, so it is read inside Suspense.
// key={roomId} gives every room fresh state when you switch rooms.
export default function RoomPage({ params }: PageProps<"/rooms/[roomId]">) {
  return (
    <Suspense fallback={<State loading>Loading room…</State>}>
      {params.then(({ roomId }) => (
        <RoomView key={roomId} roomId={roomId} />
      ))}
    </Suspense>
  );
}
