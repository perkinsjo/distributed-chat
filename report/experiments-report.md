# Distributed Live Chat: Experiments Report

CS6650 Building Scalable Distributed Systems, Group 14
Joseph Perkins, Ashutosh Tyagi, Sukanya Sudhir Shete, Sai Varshini Thupakula

## Setup

Everything was deployed on AWS (us-east-1) with the Terraform in `terraform/`.

| Part     | Setup                                                                                                                                                                                |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Chat API | Go service on ECS Fargate (0.25 vCPU, 512 MB per task) behind an Application Load Balancer                                                                                           |
| Database | 3 PostgreSQL nodes, each on its own EC2 `t3.small`. Every node accepts writes. A sync worker on each node copies new rows from the other two nodes about once a second               |
| Routing  | Each user is assigned a home DB node. If that node does not answer within 2 s, the API uses the next one                                                                             |
| Load     | Locust from a laptop in Boston. Each user creates its own room, then sends messages (50%), reads recent messages (40%) and lists its rooms (10%), with 0.1 to 0.5 s between requests |

All scripts, raw results, Locust reports and screenshots are in `experiments/`.

## Experiment 1: Increasing load

**Purpose:** find the maximum throughput of one fixed setup (2 API tasks, autoscaling off), which part reaches its limit first, and how latency behaves after that point.

| Users | Requests/s | p50 (ms) | p95 (ms) | p99 (ms) | Failures |
| ----- | ---------- | -------- | -------- | -------- | -------- |
| 25    | 74         | 28       | 46       | 71       | 0        |
| 50    | 147        | 28       | 45       | 110      | 0        |
| 100   | 289        | 31       | 52       | 70       | 0        |
| 200   | 557        | 27       | 46       | 120      | 0        |
| 400   | 846        | 120      | 330      | 490      | 0        |
| 800   | 810        | 250      | 1,700    | 6,000    | 958 (1%) |

<img src="../experiments/charts/exp1-load.png" width="100%">

<img src="../experiments/screenshots/exp1-dashboard-u400-800.png" width="100%">

**Observations:**

- Up to 200 users, throughput doubled each time the users doubled, and latency stayed flat at around 28 ms.
- The limit was about 850 requests/s, at 400 users. At 800 users throughput did not increase any more, p99 went up to 6 s and 1% of requests failed.
- ECS CPU reached 99% while DB node CPU stayed under 15%. The API tasks were the bottleneck, not the databases.
- The failures were `503` responses, which the API returns when it cannot reach any database. The databases were not down. The overloaded API could not complete its database calls within the 2 s timeout, so it treated them as failed nodes.

**Limitations:** a single load-generating laptop, 2-minute runs, one request mix, and small API tasks.

## Experiment 2: Number of API tasks

**Purpose:** check whether adding API tasks increases capacity. We ran the same load (800 users) with 1, 2 and 4 tasks. The 2-task result is the 800-user run from Experiment 1.

| API tasks | Requests/s | p50 (ms) | p95 (ms) | p99 (ms) | Failures     |
| --------- | ---------- | -------- | -------- | -------- | ------------ |
| 1         | 452        | 730      | 4,700    | 6,100    | 1,956 (3.6%) |
| 2         | 810        | 250      | 1,700    | 6,000    | 958 (1%)     |
| 4         | 1,267      | 200      | 580      | 910      | 0            |

<img src="../experiments/charts/exp2-tasks.png" width="100%">

**Observations:**

- Throughput went from 452 to 810 to 1,267 requests/s (1.8x, then 1.56x).
- With 4 tasks there were no failures and p99 dropped from 6 s to under 1 s.
- DB node CPU stayed around 13% even with 4 tasks, so the databases still had a lot of spare capacity.
- Since the API keeps no state, adding tasks is the simplest way to handle more load.

**Limitations:** we did not test more than 4 tasks, so we did not reach the next bottleneck.

## Experiment 3: Database node failure

**Purpose:** check whether users notice when a database node goes down. Under 200 users, we stopped Postgres on node 1 for 90 s and then started it again.

<img src="../experiments/charts/exp3-node-failure.png" width="100%">

<img src="../experiments/screenshots/exp3-db-down-up.png" width="100%">

**Observations:**

- 0 failed requests out of 140,209. p99 was 110 ms, the same as with no failure (120 ms).
- The API marked node 1 as down 1.4 s after it stopped, and as up again 3.7 s after it restarted. Users on node 1 were served by nodes 2 and 3 in the meantime.
- The restart had more effect than the failure: for a few seconds, average latency rose to about 480 ms and throughput dropped, while node 1 caught up on the writes it had missed.

**Issue found and fixed:** in our first run of this experiment, node 1 was still 38,201 messages behind the other nodes after it restarted, and it never caught up. The sync worker container shared the Postgres container's network. When Postgres restarted, the sync worker was left without a working network, but it kept running, so Docker did not restart it and no error appeared anywhere. We changed the sync worker to use the host's network (`terraform/modules/db_nodes/user_data.sh.tpl`) and ran the experiment again. The results above are from that second run: node 1 caught up by itself and all 3 nodes ended with the same data.

**Limitations:** stopping a container is a clean failure. A crashed machine or a slow node may behave differently.

## Experiment 4: Network partition

**Purpose:** our design chooses availability over consistency. We tested this by cutting node 3 off from nodes 1 and 2 for 90 s under 200 users (`experiments/partition_aws.sh`). Only traffic between database nodes was blocked, so the API could still write to both sides.

<img src="../experiments/charts/exp4-partition.png" width="100%">

<img src="../experiments/screenshots/exp4-replication-lag.png" width="100%">

**Observations:**

- Both sides kept accepting writes: 0 failed requests out of 169,311.
- The difference in message count between node 1 and node 3 grew by about 90 messages per second, up to 8,226. Nodes 1 and 2 stayed in sync with each other.
- After the partition was removed, node 3 received about 18,900 messages and node 1 about 10,600. All 3 nodes matched again within 3 seconds (our sampling interval).
- Replication lag peaked at about 97 s, which is the length of the partition, and went back to normal straight after.
- During the partition, users on node 3 could not see messages from users on nodes 1 and 2. This is the consistency we gave up for availability.

**Limitations:** one partition (one node against two) of one length. We compared message counts between nodes, not every row.

## Experiments 5 and 6: Conflicting updates and duplicate messages

**Conflicting subscription changes:** during the same partition, we changed two users' subscriptions on both sides.

| User       | Changes during the partition                                   | Expected     | Result on all 3 nodes |
| ---------- | -------------------------------------------------------------- | ------------ | --------------------- |
| conflict-a | Node 1 unsubscribed, then node 3 unsubscribed and resubscribed | subscribed   | subscribed            |
| conflict-b | Node 3 unsubscribed and resubscribed, then node 1 unsubscribed | unsubscribed | unsubscribed          |

All 3 nodes agreed after the partition was removed. The latest change won, no matter which node it was made on. The limitation of last-writer-wins is that the earlier change is lost without any notice.

**Duplicate messages** (`experiments/duplicates_aws.sh`):

| Test                                               | Expected                                   | Result                         |
| -------------------------------------------------- | ------------------------------------------ | ------------------------------ |
| Same message sent 50 times at once                 | 1 created (201), 49 already existing (200) | 1 created, 49 already existing |
| Same message ID with a different text              | rejected (409)                             | 409                            |
| Same message written directly to node 1 and node 3 | 1 copy on every node                       | 1 copy on every node           |

Because the client chooses the message ID, retries never create duplicate messages.

## Conclusions

- The API tasks were always the first bottleneck. Adding tasks raised throughput from 452 to 1,267 requests/s, while the databases never went above about 15% CPU.
- A database node failure and a network partition both caused zero failed requests, and the nodes matched again within seconds.
- The costs were stale data during a partition, short latency spikes when a node rejoined, and overload being mistaken for a database failure.
- The sync worker bug showed that a database being up does not mean it is in sync. An alarm on replication lag would have caught it straight away.
