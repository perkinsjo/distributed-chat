# Terraform: AWS deployment

Deploys the chat system to AWS Learner Lab (us-east-1):

| Piece | What Terraform creates |
|---|---|
| Network | VPC `10.0.0.0/16`, two public subnets in two AZs, internet gateway, security groups |
| Chat API | ECR repo, image built from `../api`, ECS Fargate service (2–4 tasks, CPU autoscaling) |
| Load balancer | ALB on port 80, health check on `/healthz`; `/ws` goes to the realtime gateway, everything else to the API. Port 3000 goes to the web app |
| Realtime | ElastiCache Redis (one `cache.t3.micro` node) and the gateway (`../api/cmd/gateway`) as a second ECS service, 1 task, in its own cluster |
| Web app | ECR repo `chat-web`, image built from `../web`, ECS service (1 task, 0.5 vCPU / 1 GB) in its own cluster |
| Database | 3 EC2 nodes running Postgres 18 in Docker, each with a sync worker (image built from `../syncer`). Fixed private IPs, schema loaded on first boot |
| Observability | CloudWatch log groups for the API, gateway, web app and sync workers, one dashboard including replication lag |

Security groups: the ALB is open on ports 80 and 3000; API, gateway and web tasks only accept traffic from the ALB;
Postgres (5432) only accepts the tasks and the other DB nodes; Redis (6379) only accepts the tasks;
SSH (22) only accepts `my_ip_cidr`.

## Prerequisites

Works the same on Windows, macOS and Linux.

- Terraform 1.5 or newer
- Docker running locally (Terraform builds and pushes the API image)
- AWS Learner Lab started, with its credentials in `~/.aws/credentials`
  (AWS Details → AWS CLI → copy into the `[default]` profile). They expire with the lab
  session (about 4 hours), so refresh them before each `apply`/`destroy`.
- For SSH: the Learner Lab key (AWS Details → Download PEM, `labsuser.pem`)

On Apple Silicon Macs the image is built for `linux/amd64` through emulation, so the first
build is slower; that is expected.

## Deploy

```sh
cd terraform
cp terraform.tfvars.example terraform.tfvars   # then set my_ip_cidr
terraform init
terraform plan        # read it: anything that says "must be replaced" on a DB node loses data
terraform apply
```

`terraform apply` only finishes once the API, gateway and web services are running and
passing their load balancer health checks, so the URLs in the outputs work as soon as they
are printed. The first apply takes about 5–10 minutes, plus however long ElastiCache takes
to create Redis. API tasks may restart once or twice while the DB nodes finish booting
(Docker install and initdb); apply waits through that.

Outputs:

| Output | Use |
|---|---|
| `alb_url` | Base URL of the API, e.g. `curl $(terraform output -raw alb_url)/healthz` |
| `dashboard_url` | CloudWatch dashboard |
| `db_node_public_ips` | SSH targets |
| `db_node_private_ips` | Addresses the API and sync use |
| `ecs_cluster_name`, `ecs_service_name` | For `aws ecs` commands |
| `web_url` | The chat app in a browser, `http://<alb-dns>:3000` |
| `ws_url` | The gateway, `ws://<alb-dns>/ws`. The web image is built with it as `NEXT_PUBLIC_WS_URL` |
| `syncer_log_group` | CloudWatch log group of the sync workers |

The web image is rebuilt when a file it is built from changes (`src/**/*.{ts,tsx,css}`, `package.json`,
`package-lock.json`, `next.config.ts`, `tsconfig.json`, `Dockerfile`) or when `ws_url` changes.
On Apple Silicon its first build (`npm ci` and `next build` under emulation) takes several minutes.

Redeploying the API after a code change is just `terraform apply`: the API and gateway images are rebuilt
when a build input changes (non-test `.go` files, `go.mod`, `go.sum`, `Dockerfile`), and
ECS rolls out the new digest. Edits to docs, tests, scripts or compose files in `../api`
do not rebuild or restart the API, so they are safe during an experiment. If the API ever
needs a new build input (for example `go:embed` files), add it to `api_build_inputs` in
`main.tf`.

For scalability experiments, task size is set with `api_cpu` / `api_memory` and the task
range with `min_capacity` / `max_capacity` in `terraform.tfvars`.

## Deploying from a different machine

Terraform state (`terraform.tfstate`) is kept locally on the machine that ran `apply`
and is git-ignored. It is the only record of what was created. Each teammate's Learner Lab
is a separate AWS account, so:

- **Deploying into your own lab:** just follow the steps above on your machine.
- **Taking over someone else's running deployment** (same lab account): copy their
  `terraform/terraform.tfstate` to your machine first. Without it, `apply` tries to create
  everything again and fails with "already exists" errors (ECR repo, ALB, target group,
  log group); `destroy` would not know what to delete.
- **Simplest handover:** the current owner runs `terraform destroy`, the next person runs
  `terraform apply` in their own lab.

Never run `apply` for the same lab account from two machines at the same time.

## Working with the DB nodes

```sh
ssh -i labsuser.pem ec2-user@<db_node_public_ip>
sudo docker ps
sudo docker exec -it postgres psql -U chat chat
```

Bootstrap output is in `/var/log/cloud-init-output.log` on each node.
Postgres logs are on the node: `sudo docker logs postgres`. Sync worker logs are in CloudWatch,
in the `syncer_log_group` output, one stream per node.
The dashboard lists when the API saw each DB node go down and come back, which is the
timeline for DB failure experiments.

Simple node failure for experiments:

```sh
sudo docker stop postgres    # node down
sudo docker start postgres   # node back
```

The sync worker runs on the host network, so it keeps working when Postgres restarts and
the node catches up on its own. Stopping the EC2 instance also works; the data volume
survives a stop/start.

## Rebuilding DB nodes

Terraform deliberately ignores changes to a DB node's AMI and user data, so a new
Amazon Linux release or an edit to `db/schema.sql` never replaces nodes (and deletes their
data) as a side effect of `apply`. The schema is only loaded on a node's first boot.

To apply a new schema, or to start from empty databases, replace the nodes explicitly:

```sh
terraform apply \
  -replace='module.db_nodes.aws_instance.node[0]' \
  -replace='module.db_nodes.aws_instance.node[1]' \
  -replace='module.db_nodes.aws_instance.node[2]'
```

Replaced nodes keep their private IPs, so the API config does not change.

## Tear down

```sh
terraform destroy
```

Do this at the end of every session: Learner Lab budget is limited, and the ECR repo,
log group and dashboard are all deleted with it.

## Troubleshooting

- **API tasks keep restarting for more than ~10 minutes after the first apply.** Check
  `/healthz` (it lists each DB node) and the DB nodes' `cloud-init-output.log`.
- **`Cannot connect to the Docker daemon`.** Start Docker Desktop. With Colima, Rancher
  Desktop or Podman, set `DOCKER_HOST` to that engine's socket before `terraform apply`.
- **`Cannot connect to the Docker daemon at unix:///var/run/docker.sock` on macOS with Docker
  Desktop running.** Run `export DOCKER_HOST=unix://$HOME/.docker/run/docker.sock` in the same
  terminal, or enable "Allow the default Docker socket to be used" in Docker Desktop's
  Advanced settings.
- **`error getting credentials` / `ExpiredToken`.** The Learner Lab session expired; refresh
  `~/.aws/credentials`.
- **SSH `Permission denied (publickey)`.** The `labsuser.pem` is from a different lab session.
  Download it again from AWS Details.
- **`.terraform.lock.hcl` changed after `terraform init`.** Terraform added checksums for
  your OS; that is normal and safe to commit.