# Infra Progress

This file tracks the Terraform / AWS infrastructure work for the chat app.
Each step is one commit. When a step is done, add a line to the log with its commit id.

## Plan
1. Branch sai/infra and this progress file
2. Terraform setup (providers, variables, outputs)
3. Network (VPC, subnets, security groups)
4. ECR, log group, API image build
5. DB nodes (3 EC2 with Postgres)
6. Load balancer
7. ECS service and autoscaling
8. CloudWatch dashboard
9. Terraform README
10. Deploy and test in Learner Lab
11. Testing: Locust, failure and partition tests

## Log
- Step 1 (e2ab852): branch created from ashutosh/rest-api, progress file added
- Step 2 (cda2aff): terraform folder with providers and base variables
- Step 3 (11654fd): network module (VPC, 2 public subnets, security groups for ALB, ECS and DB)
- Step 4 (c4b875a): ECR repo, log group, API image build and push
- Step 5 (18b9bc1): 3 EC2 DB nodes running Postgres in Docker with fixed private IPs, schema loaded on first boot
- Step 6 (e89b1d0): ALB on port 80 with /healthz target group
- Step 7 (2a069e7): ECS Fargate service for the API (2-4 tasks, CPU autoscaling), DB_NODES wired to the 3 DB nodes
- Step 8 (99ed381): CloudWatch dashboard (ECS, ALB latency and errors, DB node CPU and network, API logs by route)
- Step 9 (14b0448): README and tfvars example, Windows-safe DB user data, DB nodes never replaced by apply, API rebuilt only on code changes, api_cpu/api_memory, DB down/up widget

## Waiting on other components
- Joseph: sync worker reads DB credentials and peers from env. Then infra runs it on each DB node.
- Ashutosh / Joseph: `node_info` schema with `db/init/02-node-id.sh`. Then infra passes `NODE_ID` to each node.
- Joseph: sync worker emits replication lag. Then infra adds the lag widget.
