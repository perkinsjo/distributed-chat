"use client";

// Layout for every /rooms page: top bar, room list on the left, the page on the right.
// On small screens the room list becomes a drawer opened from the menu button.
// Sends signed-out visitors back to the sign-in page.
import { Suspense, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { signOut, useUser } from "@/lib/session";
import { Avatar } from "./Avatar";
import { ChatProvider, useChat } from "./ChatProvider";
import HealthBar from "./HealthBar";
import { LogOutIcon, MenuIcon, MessageIcon, ZapIcon } from "./icons";
import RoomSidebar from "./RoomSidebar";

export default function AppShell({ children }: { children: React.ReactNode }) {
  const user = useUser();
  const router = useRouter();
  const [navOpen, setNavOpen] = useState(false);

  useEffect(() => {
    if (user === null) router.replace("/");
  }, [user, router]);

  const closeNav = () => setNavOpen(false);
  const sidebarPlaceholder = <aside className="sidebar" />;

  return (
    <ChatProvider user={user ?? ""}>
      <div className="shell" data-nav={navOpen ? "open" : "closed"}>
        <header className="topbar">
          <button
            className="icon-btn topbar__menu"
            aria-label="Rooms"
            onClick={() => setNavOpen((v) => !v)}
          >
            <MenuIcon />
          </button>
          <div className="brand">
            <span className="brand__mark">
              <MessageIcon />
            </span>
            <span className="brand__name">Live Chat</span>
            <span className="brand__tag">Group 14</span>
          </div>
          {user && <TopBarStatus />}
        </header>

        <div className="shell__body">
          <div className="shell__scrim" onClick={closeNav} />
          {user ? (
            <Suspense fallback={sidebarPlaceholder}>
              <RoomSidebar onNavigate={closeNav} />
            </Suspense>
          ) : (
            sidebarPlaceholder
          )}
          <main className="shell__main">{children}</main>
        </div>
      </div>
    </ChatProvider>
  );
}

function TopBarStatus() {
  const { user, realtime } = useChat();
  return (
    <>
      <HealthBar />
      <div className="topbar__right">
        {realtime !== "off" && (
          <span
            className="pill"
            data-tone={realtime === "live" ? "ok" : "warn"}
            data-realtime={realtime}
            title={realtime === "live" ? "Realtime" : "Reconnecting"}
          >
            <ZapIcon />
            <span className="realtime__label">
              {realtime === "live" ? "Realtime" : "Reconnecting"}
            </span>
          </span>
        )}
        <span className="me">
          <Avatar name={user} size="sm" />
          <span className="me__name">{user}</span>
        </span>
        <button
          className="btn btn--ghost btn--sm"
          onClick={signOut}
          title="Sign out"
        >
          <LogOutIcon />
          <span className="signout__label">Sign out</span>
        </button>
      </div>
    </>
  );
}
