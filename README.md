# Distributed Live Chat

CS6650 Building Scalable Distributed Systems, final project, Group 14: Joseph Perkins, Ashutosh Tyagi, Sukanya Sudhir Shete and Sai Varshini Thupakula.

Live Chat is a group chat service. Users create rooms, subscribe to them, and send and read messages. The data lives on three PostgreSQL databases, and every one of them accepts writes. If a database goes down, or the network cuts the databases off from each other, people can still chat. Once the databases can reach each other again, sync workers copy over the rows each one missed, and all three end up with the same data.

We built it to find out what it takes to keep a chat service available through failures, and what that costs in consistency, latency and complexity.

![The chat app](docs/screenshots/02-room.png)

## Graded components

| Component | Marks | Where |
|---|---|---|
| Code | 5 | This repository: [commit history](https://github.com/perkinsjo/distributed-chat/commits/main), [pull requests](https://github.com/perkinsjo/distributed-chat/pulls?q=is%3Apr) and [contributors](https://github.com/perkinsjo/distributed-chat/graphs/contributors). [How the project progressed](#how-the-project-progressed) gives a summary |
| Project management | 5 | [docs/project-management.md](docs/project-management.md) |
| Experiments | 10 | Report: [report/experiments-report.pdf](report/experiments-report.pdf). Scripts, raw results and screenshots: [experiments/](experiments/) |
| Community engagement | 5 | Our post in the Piazza project folder: https://piazza.com/class/mtjky38bxxi60o/post/1188# |
| Presentation slides | | [slides/presentation.pdf](slides/presentation.pdf) |

## Team

| Member | Main work |
|---|---|
| Joseph Perkins | Database schema and triggers, sync workers, conflict handling, replication lag logging |
| Ashutosh Tyagi | Chat API with database failover, realtime gateway with Redis, web app, local Docker setup, smoke tests and failure drills |
| Sukanya Sudhir Shete | Terraform review and fixes, per-node IDs, Postgres 18 on the database nodes, merging the infrastructure |
| Sai Varshini Thupakula | First version of the Terraform, AWS deployment, all six experiments, the experiments report |

## How the project progressed

The first week was design only. After that each of us owned one part, built it on our own branches (`ashutosh/rest-api`, `sync-application`, `sai/infra`, `sukanya/infra-node-id` and others) and merged it into `main` through a pull request. We had agreed on the API spec, the database schema and the environment variables early, so the parts could be built in parallel.

| Week | What happened |
|---|---|
| Nov 16 to 22 | Design: system diagram, database schema, OpenAPI spec and proposal, all in [design/](design/) |
| Nov 23 to 29 | API skeleton: configuration, errors, validation, logging (Ashutosh) |
| Nov 30 to Dec 6 | API finished for every endpoint, with failover between database nodes, smoke tests and failure drills (Ashutosh). Sync worker and a local three-node cluster with partition scripts (Joseph). First Terraform for AWS (Sai), then fixes and a deploy guide (Sukanya). Web app and realtime gateway (Ashutosh) |
| Dec 7 to 12 | API, sync worker and web app merged ([PR 6](https://github.com/perkinsjo/distributed-chat/pull/6)). Terraform merged ([PR 5](https://github.com/perkinsjo/distributed-chat/pull/5)), with Redis and the web app added (Ashutosh). Per-node IDs and Postgres 18 ([PR 8](https://github.com/perkinsjo/distributed-chat/pull/8), Sukanya). Sync worker deployed on AWS with lag logging ([PR 9](https://github.com/perkinsjo/distributed-chat/pull/9), Joseph). Full AWS deployment, six experiments and the report (Sai) |

[docs/project-management.md](docs/project-management.md) has the day-by-day timeline, how the plan changed, and the problems we ran into.

## Architecture

![System diagram](design/system_diagram.png)

| Part | What it does | Code |
|---|---|---|
| Chat API | Go REST service on ECS Fargate behind an Application Load Balancer. Each user has a home database; if that one is down, the API uses another | `api/` |
| Databases | Three PostgreSQL nodes on EC2. Each one accepts reads and writes | `db/` |
| Sync workers | One per database. About once a second, each copies new rooms, messages and subscriptions from the other two databases | `syncer/` |
| Realtime gateway | WebSocket server that pushes new messages to subscribers. The API publishes them through Redis | `api/cmd/gateway` |
| Web app | Next.js frontend | `web/` |
| Infrastructure | Terraform for the VPC, ALB, ECS, the EC2 database nodes, Redis and a CloudWatch dashboard | `terraform/` |

We chose availability over consistency: every database accepts writes, even when it cannot reach the other two. Clients generate the IDs (UUIDv7), so retrying a request never creates a duplicate. Messages and rooms are never edited, which means the sync workers only copy new rows. Subscriptions can change on two databases at once, and there the latest change wins.

There is no login. Users identify themselves with an `X-User-ID` header, so that we could spend our time on the distributed parts.

The API is specified in [design/api_doc.yaml](design/api_doc.yaml) and the schema is in [db/schema.sql](db/schema.sql). [docs/features.md](docs/features.md) walks through every feature of the app with screenshots, including what users see when a database is down.

## Results

We ran six experiments on the AWS deployment on Dec 11. The [experiments report](report/experiments-report.pdf) has the details and charts.

| Experiment | What we found |
|---|---|
| 1. Increasing load | With 2 API tasks, throughput topped out at about 850 requests/s, at 400 users. The API tasks reached 99% CPU while the databases stayed under 15% |
| 2. Number of API tasks | At 800 users, 1 task handled 452 requests/s and 3.6% of requests failed. 4 tasks handled 1,267 requests/s with no failures, and p99 fell from 6.1 s to 0.91 s |
| 3. Database node failure | Postgres on one node was stopped for 90 s under 200 users. 0 of 140,209 requests failed |
| 4. Network partition | One node was cut off from the other two for 90 s. 0 of 169,311 requests failed. The cut-off node fell up to 8,226 messages behind, and all three matched again within 3 s of the partition ending |
| 5. Conflicting updates | Subscriptions were changed on both sides of the partition. All three nodes agreed afterwards on the latest change |
| 6. Duplicate messages | The same message, sent 50 times at once, was stored once |

The first run of experiment 3 found a bug. After Postgres restarted, node 1 stayed 38,201 messages behind and never caught up: its sync worker had shared the Postgres container's network, lost it on the restart, and kept running without an error. The sync worker now uses the host's network, and the second run, reported above, caught up on its own.

## Repository layout

| Path | Contents |
|---|---|
| `api/` | Chat API and realtime gateway (Go), unit tests, smoke tests and failure drills |
| `syncer/` | Sync worker (Go) |
| `db/` | Database schema and the script that sets each node's ID |
| `web/` | Web app (Next.js) |
| `terraform/` | AWS infrastructure |
| `scripts/` | Scripts for the local cluster: cut a node off, compare the nodes, write test data |
| `experiments/` | Experiment scripts, raw results, charts and screenshots |
| `report/` | Experiments report, as a PDF and its Markdown source |
| `design/` | Week 1 design: proposal, system diagram, schema diagram, OpenAPI spec |
| `docs/` | Project management, feature tour, how to run locally |
| `slides/` | Presentation slides |

## Run it locally

You need Docker Desktop.

```bash
make up
```

This starts the three databases with their sync workers, the API, Redis, the gateway and the web app. Open http://localhost:3000. `make` on its own lists the other commands, and [docs/run-locally.md](docs/run-locally.md) explains them.

## Deploy to AWS

You need Terraform, Docker and an AWS Learner Lab session. [terraform/README.md](terraform/README.md) has the full guide.

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply
```
