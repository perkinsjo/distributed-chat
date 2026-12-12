# Distributed Live Chat

CS6650 Building Scalable Distributed Systems, final project, Group 14.

A chat service where users create rooms, send and read messages, and subscribe to rooms. Any server can handle any request, and the data is stored on three PostgreSQL databases that all accept writes. If a database goes down, or the network splits the databases apart, users can keep chatting. The databases sync with each other and end up with the same data once they can reach each other again.

We built it to see what it takes to keep a service available through failures, and what that costs in consistency, latency and complexity.

## Submission

| Graded part | Where |
|---|---|
| 1. Code | This repository. Commit history on `main` and the merged branches |
| 2. Project management | [docs/project-management.md](docs/project-management.md) |
| 3. Experiments report | [report/experiments-report.pdf](report/experiments-report.pdf). Experiment code and results: [experiments/](experiments/) |
| 5. Presentation slides | [slides/presentation.pdf](slides/presentation.pdf) |

## Architecture

![System diagram](design/system_diagram.png)

| Part | What it does | Code |
|---|---|---|
| Chat API | Go REST service on ECS Fargate behind an Application Load Balancer. Each user has a home database; if it is down, the API uses another one | `api/` |
| Databases | Three PostgreSQL nodes on EC2. Every node accepts reads and writes | `db/` |
| Sync workers | One per database. Every second it copies new rooms, messages and subscriptions from the other two databases | `syncer/` |
| Realtime gateway | WebSocket server that pushes new messages to subscribers, fed by Redis | `api/cmd/gateway` |
| Web app | Next.js frontend | `web/` |
| Infrastructure | Terraform for the VPC, ALB, ECS, EC2 database nodes, Redis and the CloudWatch dashboard | `terraform/` |

Main design choices:

- **Availability over consistency.** Every database accepts writes, even when it cannot reach the others.
- **Client-generated IDs (UUIDv7).** Retrying a request never creates a duplicate.
- **Conflicts.** Messages and rooms are never edited, so the databases only copy new rows. Subscriptions can change on two databases at once; the latest change wins.
- **No authentication.** Users identify themselves with an `X-User-ID` header, to keep the focus on the distributed parts.

The API is specified in [design/api_doc.yaml](design/api_doc.yaml) and the database schema is in [db/schema.sql](db/schema.sql).

## Run it locally

Needs Docker Desktop.

```bash
make up
```

This starts the three databases with their sync workers, the API, Redis, the gateway and the web app. Open http://localhost:3000. Details are in [docs/RUN-LOCALLY.md](docs/RUN-LOCALLY.md).

## Deploy to AWS

Needs Terraform, Docker and an AWS Learner Lab session. See [terraform/README.md](terraform/README.md).

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply
```

## Experiments

We ran six experiments on AWS: increasing load, scaling the API, a database node failure, a network partition, conflicting updates and duplicate messages. The results are in the [experiments report](report/experiments-report.pdf), and the scripts and raw data are in [experiments/](experiments/).

## Team

| Member | Part |
|---|---|
| Joseph Perkins | Database schema, sync workers, conflict handling |
| Ashutosh Tyagi | Chat API, realtime gateway, web app |
| Sukanya Sudhir Shete | AWS infrastructure and Terraform |
| Sai Varshini Thupakula | Infrastructure support, experiments and testing |