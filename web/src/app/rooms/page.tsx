import { HashIcon } from "@/components/icons";
import State from "@/components/State";

export default function RoomsHome() {
  return (
    <State icon={<HashIcon />} title="No room open">
      Pick a room from the list, or create a new one.
    </State>
  );
}
