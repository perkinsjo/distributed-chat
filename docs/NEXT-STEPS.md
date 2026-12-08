# What's left to do

Handover for **Sukanya** (AWS) and **Sai** (testing).

| Part                                              | Status                                     |
| ------------------------------------------------- | ------------------------------------------ |
| Database, sync workers (Joseph)                   | Done, works locally                        |
| Chat API, realtime gateway, frontend (Ashutosh)   | Done, works locally                        |
| Terraform: network, ALB, API, DB nodes, dashboard | Written. **Sync and node IDs are missing** |
| Deploy to Learner Lab                             | To do                                      |
| Load, failure and partition experiments           | To do                                      |
| Report and presentation                           | To do                                      |

---

## Sukanya: AWS

### 1. Node IDs

`node_info.node_id` must be 1, 2 and 3 on the three database nodes. `schema.sql` sets it to 1 on
all of them.

### 2. Sync worker on each database node

The worker is in `syncer/`. It needs:

| Setting        | Value                                                                   |
| -------------- | ----------------------------------------------------------------------- |
| `NODE_ID`      | The node's own ID                                                       |
| `PEERS`        | The other two nodes, as `id:ip,id:ip`                                   |
| Database login | User `user`, password `password`, database `chatdb` (fixed in its code) |

### 3. Replication lag on the CloudWatch dashboard

### 4. Deploy to Learner Lab

`/healthz` shows all three nodes `up`, and `api/scripts/smoke.sh` passes.

---

## Sai: experiments on AWS

| #   | Experiment                                    | Measure                                                   |
| --- | --------------------------------------------- | --------------------------------------------------------- |
| 1   | Increasing load with Locust                   | Throughput, p50, p95, p99                                 |
| 2   | Load with different numbers of API tasks      | Throughput                                                |
| 3   | Database node failure                         | Errors and response times                                 |
| 4   | Network partition                             | Whether writes are accepted, time until nodes match again |
| 5   | Conflicting subscription changes on two nodes | Whether all nodes end up the same                         |
| 6   | Duplicate sends                               | Whether only one message is stored                        |

---
