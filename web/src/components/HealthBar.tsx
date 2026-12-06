"use client";

// Polls /healthz every 3 s: an API pill plus one segment per database node. During the
// failure drills (make failover, drills.sh) you can watch a node go down here while the
// chat keeps working.

import { useEffect, useState } from "react";
import { api, type Health } from "@/lib/api";

const POLL_MS = 3000;

export default function HealthBar() {
  const [health, setHealth] = useState<Health | null | undefined>(undefined);

  useEffect(() => {
    const ctrl = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const tick = async () => {
      const h = await api.health(ctrl.signal);
      if (ctrl.signal.aborted) return;
      setHealth(h);
      timer = setTimeout(tick, POLL_MS);
    };
    tick();
    return () => {
      ctrl.abort();
      clearTimeout(timer);
    };
  }, []);

  if (health === undefined) return null;
  if (health === null || !health.db_nodes) {
    return (
      <div className="health">
        <span className="pill" data-tone="bad" data-api="unreachable">
          <span className="dot" />
          API unreachable
        </span>
      </div>
    );
  }

  const up = health.status === "OK";
  const label = health.draining ? "draining" : up ? "up" : "down";
  const nodes = Object.entries(health.db_nodes).sort(
    ([a], [b]) => Number(a) - Number(b),
  );

  return (
    <div className="health">
      <span
        className="pill"
        data-tone={health.draining ? "warn" : up ? "ok" : "bad"}
        data-api={label}
        title={`/healthz: ${health.status}`}
      >
        <span className="dot" />
        API<span className="health__api-label">{label}</span>
      </span>
      <span className="health__nodes">
        {nodes.map(([id, state]) => (
          <span
            key={id}
            className="node"
            data-node={id}
            data-state={state}
            title={`DB node ${id}: ${state}`}
          >
            <span className="dot" />
            db{id}
          </span>
        ))}
      </span>
    </div>
  );
}
