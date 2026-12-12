# Project Management

How we went from the initial design to the final system: how we split the work, who did what, how the plan changed, and the problems we ran into.

## Starting point

Week 1 (Nov 16 to 22) was design only. We agreed on:

- the architecture (load balancer, stateless API, three multi-leader PostgreSQL nodes, sync workers, optional realtime gateway): [design/system_diagram.png](../design/system_diagram.png)
- the database schema: [design/database_schema.png](../design/database_schema.png)
- the full REST API as an OpenAPI spec: [design/api_doc.yaml](../design/api_doc.yaml)
- the proposal: [design/Distributed_Live_Chat_Proposal.pdf](../design/Distributed_Live_Chat_Proposal.pdf)

## How we split the work

We split the system into parts that each have one owner, and fixed the interfaces between them early so everyone could work in parallel:

| Interface | Between | Defined in |
|---|---|---|
| REST API spec | API and everyone who calls it (frontend, tests) | `design/api_doc.yaml` |
| Database schema | API and sync workers | `db/schema.sql` |
| Environment variables (`DB_NODES`, `NODE_ID`, `PEERS`, DB login) | Infrastructure and the services | `api/README.md`, `syncer/README.md`, `terraform/` |

| Member | Owned | Main work |
|---|---|---|
| Joseph Perkins | Database | Schema and triggers, sync workers, conflict handling, replication lag logging |
| Ashutosh Tyagi | API | Chat API, database failover, realtime gateway with Redis, web app, local Docker setup, smoke tests and failure drills |
| Sukanya Sudhir Shete | Infrastructure | Terraform review and fixes, per-node IDs, Postgres 18 on the nodes, merging the infrastructure |
| Sai Varshini Thupakula | Testing, infrastructure support | First version of the Terraform, AWS deployment, all six experiments, the report |

Each person worked on their own branch and merged into `main` through pull requests.

## Timeline

| Date | What happened |
|---|---|
| Nov 18 | Design documents committed (Joseph) |
| Nov 24 | API skeleton: config, errors, validation, logging (Ashutosh) |
| Dec 1 | API complete for every endpoint, with failover between database nodes, Dockerfile, smoke tests and failure drills (Ashutosh) |
| Dec 4 | Sync application and a local three-node cluster with partition scripts (Joseph) |
| Dec 4 | Terraform: network, ECR, database nodes, load balancer, ECS, autoscaling, CloudWatch dashboard (Sai) |
| Dec 5 to 6 | Sync worker integrated with the API, web app, realtime gateway (Ashutosh) |
| Dec 6 | Terraform fixes: Windows line endings, protecting database nodes from being replaced, deploy guide (Sukanya) |
| Dec 8 | API, sync worker and web app merged into `main` ([PR 6](https://github.com/perkinsjo/distributed-chat/pull/6)) |
| Dec 10 | Terraform merged into `main` ([PR 5](https://github.com/perkinsjo/distributed-chat/pull/5)). Redis and web app added to Terraform (Ashutosh) |
| Dec 11 | Per-node IDs and Postgres 18 ([PR 8](https://github.com/perkinsjo/distributed-chat/pull/8), Sukanya). Sync worker deployed on AWS with configurable login and lag logging ([PR 9](https://github.com/perkinsjo/distributed-chat/pull/9), Joseph) |
| Dec 11 | Full deployment on AWS, all six experiments, sync worker bug found and fixed (Sai) |
| Dec 12 | Experiments report and documentation (Sai) |

## How the plan changed

| Initial plan | What we did | Why |
|---|---|---|
| Hybrid logical clock in the API | Version computed by a database trigger | One clock per database node is simpler and is correct no matter which API task writes |
| Clients catch up with "messages after ID X" | Added `sync_token` and `since=` to the API | After a partition, late messages arrive with old IDs, so "after ID X" misses them |
| Realtime gateway and web app as stretch goals | Both built and deployed | The API and sync were done early enough |
| First AWS deployment in week 3 (Nov 30 to Dec 6) | First full deployment on Dec 11 | The sync worker had to be ready to run on the AWS nodes first |

## Problems we ran into

| Problem | Effect | Fix |
|---|---|---|
| All three database nodes started with node ID 1 | Every row looked like it came from node 1, so the origin node could not break ties between conflicting subscription changes | Each node gets its own ID at first startup (Sukanya). The API checks the ID at startup and warns on a mismatch (Ashutosh) |
| Late messages after a partition carry old IDs | A client asking for "messages after the newest ID I have" never sees messages that arrive late through sync | Added `sync_token` / `since=`, which return messages in the order they arrived on that node (Ashutosh) |
| Any change to a database node's startup script made Terraform replace the node | A routine `terraform apply` would delete the node and all its data | Terraform ignores those changes. Nodes are only replaced on purpose (Sukanya) |
| Windows line endings in the startup script | Database nodes deployed from a Windows machine failed to boot | Terraform strips them before sending the script to EC2 (Sukanya) |
| The sync worker lost its network when Postgres restarted | Found during our node failure experiment: the restarted node stayed 38,201 messages behind with no error anywhere | The sync worker now uses the host network. Verified by repeating the experiment (Sai) |
| Under overload, the API marked healthy databases as down | Requests failed with `503` even though every database was up (experiment 1) | Not fixed. Documented in the report as a tradeoff of the 2 s failover timeout |

## Tracking

- Weekly team meeting on Teams for progress and blockers.
- Handover notes in the repository: `api/README.md` (notes from the API to each teammate), `docs/infra-progress.md` (infrastructure step log), `terraform/README.md` (deploy guide).
- Every change went through a branch and a pull request, so the history shows who did what.