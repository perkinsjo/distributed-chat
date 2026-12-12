"""Draws the report charts from the CSVs in results/. Run from experiments/: python make_charts.py"""
import re
from datetime import datetime, time
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

RES = Path("results")
OUT = Path("charts")
OUT.mkdir(exist_ok=True)


def aggregated(name):
    df = pd.read_csv(RES / f"{name}_stats.csv")
    return df[df["Name"] == "Aggregated"].iloc[0]


def events(name):
    """(label, 'HH:MM:SS') pairs from a *_times.txt file."""
    out = []
    for line in (RES / f"{name}_times.txt").read_text().splitlines():
        m = re.search(r"\b(\d{2}:\d{2}:\d{2})\b", line)
        if m:
            out.append((line.replace(m.group(1), "").strip(" ,"), m.group(1)))
    return out


def clock_to_epoch(hms, day):
    return datetime.combine(day, time.fromisoformat(hms)).timestamp()


def mark(ax, x, label):
    ax.axvline(x, color="grey", linestyle="--", linewidth=1)
    ax.text(x, ax.get_ylim()[1], f" {label}", va="top", fontsize=8, color="dimgrey")


summary = []

# Experiment 1: increasing load, 2 API tasks
users = [25, 50, 100, 200, 400, 800]
e1 = pd.DataFrame([aggregated(f"exp1_u{u}") for u in users])
e1.insert(0, "users", users)
x = range(len(users))
fig, (a, b) = plt.subplots(1, 2, figsize=(10, 3.8))
a.plot(x, e1["Requests/s"], marker="o")
a.set(xticks=x, xticklabels=users, xlabel="concurrent users", ylabel="requests / s",
      title="Throughput (2 API tasks)")
for col in ["50%", "95%", "99%"]:
    b.plot(x, e1[col], marker="o", label=f"p{col[:-1]}")
b.set(yscale="log", xticks=x, xticklabels=users, xlabel="concurrent users",
      ylabel="latency (ms)", title="Latency (2 API tasks, log scale)")
b.legend()
fig.tight_layout()
fig.savefig(OUT / "exp1-load.png", dpi=200)

summary.append("## Experiment 1: increasing load (2 API tasks)\n")
summary.append("| Users | Req/s | p50 | p95 | p99 | Failures |\n|---|---|---|---|---|---|")
for _, r in e1.iterrows():
    summary.append(f"| {r['users']} | {r['Requests/s']:.0f} | {r['50%']} | {r['95%']} | {r['99%']} | {r['Failure Count']} |")

# Experiment 2: API task count at 800 users
tasks = [1, 2, 4]
e2 = pd.DataFrame([aggregated(n) for n in ["exp2_t1_u800", "exp1_u800", "exp2_t4_u800"]])
e2.insert(0, "tasks", tasks)
fig, (a, b) = plt.subplots(1, 2, figsize=(10, 3.8))
bars = a.bar([str(t) for t in tasks], e2["Requests/s"], color="tab:blue")
for bar, fails, total in zip(bars, e2["Failure Count"], e2["Request Count"]):
    a.text(bar.get_x() + bar.get_width() / 2, bar.get_height(), f"{100 * fails / total:.1f}% failed",
           ha="center", va="bottom", fontsize=8)
a.set(xlabel="API tasks", ylabel="requests / s", title="Throughput at 800 users")
b.bar([str(t) for t in tasks], e2["99%"], color="tab:orange")
b.set(xlabel="API tasks", ylabel="p99 latency (ms)", title="p99 latency at 800 users")
fig.tight_layout()
fig.savefig(OUT / "exp2-tasks.png", dpi=200)

summary.append("\n## Experiment 2: API task count (800 users)\n")
summary.append("| Tasks | Req/s | p50 | p95 | p99 | Failures |\n|---|---|---|---|---|---|")
for _, r in e2.iterrows():
    summary.append(f"| {r['tasks']} | {r['Requests/s']:.0f} | {r['50%']} | {r['95%']} | {r['99%']} | {r['Failure Count']} |")

# Experiment 3: DB node failure under load (run with the sync fix)
h = pd.read_csv(RES / "exp3b_stats_history.csv")
h = h[h["Name"] == "Aggregated"].copy()
for col in ["Requests/s", "Failures/s", "Total Request Count", "Total Average Response Time"]:
    h[col] = pd.to_numeric(h[col], errors="coerce")
t0 = h["Timestamp"].iloc[0]
day = datetime.fromtimestamp(t0).date()
h["t"] = h["Timestamp"] - t0
# Locust's history percentiles are cumulative, so take the mean latency of each interval instead
total_ms = h["Total Average Response Time"] * h["Total Request Count"]
h["interval_avg"] = total_ms.diff() / h["Total Request Count"].diff()
fig, (a, b) = plt.subplots(2, 1, figsize=(10, 5), sharex=True)
a.plot(h["t"], h["Requests/s"], label="requests / s")
a.plot(h["t"], h["Failures/s"], label="failures / s", color="tab:red")
a.set(ylabel="requests / s", title="DB node 1 stopped and restarted under 200 users")
a.legend(loc="lower left")
b.plot(h["t"], h["interval_avg"].rolling(3, min_periods=1).mean(), color="tab:purple")
b.set(xlabel="seconds since start", ylabel="mean latency per interval (ms)")
for ax in (a, b):
    for label, hms in events("exp3b"):
        if label.startswith("db1"):
            mark(ax, clock_to_epoch(hms, day) - t0, label)
fig.tight_layout()
fig.savefig(OUT / "exp3-node-failure.png", dpi=200)

# Experiment 4: partition of node 3, divergence and convergence
d = pd.read_csv(RES / "exp4_divergence.csv").dropna()
d["gap13"] = d["node1"] - d["node3"]
d["gap12"] = d["node1"] - d["node2"]
first_clock = datetime.strptime(d["time"].iloc[0], "%H:%M:%S")
fig, ax = plt.subplots(figsize=(10, 3.8))
ax.plot(d["t"], d["gap13"], label="node 1 - node 3 (cut off)")
ax.plot(d["t"], d["gap12"], label="node 1 - node 2 (same side)")
ax.set(xlabel="seconds since start", ylabel="message count difference",
       title="Divergence during a 90 s partition of node 3, and convergence after heal")
ax.legend(loc="upper left")
for label, hms in events("exp4"):
    if label.startswith(("partition", "heal")):
        x = (datetime.strptime(hms, "%H:%M:%S") - first_clock).total_seconds() + d["t"].iloc[0]
        mark(ax, x, label.split(":")[0])
fig.tight_layout()
fig.savefig(OUT / "exp4-partition.png", dpi=200)

(RES / "summary.md").write_text("\n".join(summary) + "\n")
print("charts:", ", ".join(sorted(p.name for p in OUT.glob("*.png"))))
print("tables: results/summary.md")