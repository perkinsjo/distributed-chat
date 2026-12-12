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
10. Per-node IDs, Postgres 18, Redis and web app
11. Sync worker on each DB node, replication lag widget
12. Deploy and test in Learner Lab
13. Experiments

## Log
- Step 1 (9abe293): branch created from ashutosh/rest-api, progress file added
- Step 2 (d21c2cd): terraform folder with providers and base variables
- Step 3 (7d6821a): network module (VPC, 2 public subnets, security groups for ALB, ECS and DB)
- Step 4 (139b7b0): ECR repo, log group, API image build and push
- Step 5 (04700f3): 3 EC2 DB nodes running Postgres in Docker with fixed private IPs, schema loaded on first boot
- Step 6 (8329820): ALB on port 80 with /healthz target group
- Step 7 (367e7b1): ECS Fargate service for the API (2-4 tasks, CPU autoscaling), DB_NODES wired to the 3 DB nodes
- Step 8 (29cda46): CloudWatch dashboard (ECS, ALB latency and errors, DB node CPU and network, API logs by route)
- Step 9 (3cdf844): README and tfvars example, Windows-safe DB user data, DB nodes never replaced by apply, API rebuilt only on code changes, api_cpu/api_memory, DB down/up widget
- Step 10 (ec30d15, 2dfb468, 6729018, ba2007c): Redis, realtime gateway and web app on ECS; per-node NODE_ID and Postgres 18 on the DB nodes
- Step 11 (cecf3d8): sync worker image built and run on each DB node, replication lag widget
- Step 12 (fc91aa3): deployed and smoke tested in Learner Lab; sync worker moved to the host network so it survives a Postgres restart
- Step 13 (2ee3720, 4eebf9c, 85a6bd0): all six experiments run on AWS, see experiments/ and report/