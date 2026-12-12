# Experiments

The scripts, raw results and screenshots behind the [experiments report](../report/experiments-report.pdf). All runs were on the AWS deployment from `terraform/`, on Dec 11.

## Files

| Path | What it is |
|---|---|
| `locustfile.py` | Load test: each user creates a room, then sends messages, reads messages and lists rooms |
| `partition_aws.sh` | Experiments 4 and 5: partitions DB node 3, makes conflicting subscription changes, heals, records message counts on every node |
| `duplicates_aws.sh` | Experiment 6: duplicate sends through the API and directly on two nodes |
| `make_charts.py` | Draws the report charts from `results/` into `charts/` |
| `results/` | Locust CSV and HTML reports, timings, node counts, script output |
| `charts/` | Charts used in the report |
| `screenshots/` | Locust and CloudWatch screenshots |

## Setup

Needs the stack deployed (see [terraform/README.md](../terraform/README.md)), the Learner Lab SSH key at `~/Downloads/labsuser.pem`, and Python 3.

```bash
cd experiments
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
export ALB=$(cd ../terraform && terraform output -raw alb_url)
```

## Experiment 1: Increasing load

2 API tasks (`min_capacity = 2`, `max_capacity = 2` in `terraform.tfvars`), 25 to 800 users, 2 minutes each.

```bash
for u in 25 50 100 200; do
  locust -f locustfile.py --headless -u $u -r 10 -t 2m --host $ALB --csv results/exp1_u$u --html results/exp1_u$u.html --only-summary
  sleep 60
done
for u in 400 800; do
  locust -f locustfile.py --headless --processes 4 -u $u -r 20 -t 2m --host $ALB --csv results/exp1_u$u --html results/exp1_u$u.html --only-summary
  sleep 60
done
```

Results: `results/exp1_u*`, `results/exp1_times.txt`

| 200 users | 800 users |
|---|---|
| ![](screenshots/exp1-locust-u200.png) | ![](screenshots/exp1-locust-u800.png) |

CloudWatch, 25 to 200 users and 400 to 800 users:

![](screenshots/exp1-dashboard-u25-200.png)
![](screenshots/exp1-dashboard-u400-800.png)

API errors and latency per route at 800 users:

![](screenshots/exp1-api-logs.png)

## Experiment 2: Number of API tasks

800 users with 1 and 4 tasks (set `min_capacity` and `max_capacity` to the same value and `terraform apply`). The 2-task result is `exp1_u800`.

```bash
locust -f locustfile.py --headless --processes 4 -u 800 -r 20 -t 2m --host $ALB --csv results/exp2_t4_u800 --html results/exp2_t4_u800.html --only-summary
```

Results: `results/exp2_t1_u800*`, `results/exp2_t4_u800*`, `results/exp2_times.txt`

| 4 tasks | 1 task |
|---|---|
| ![](screenshots/exp2-locust-t4.png) | ![](screenshots/exp2-locust-t1.png) |

![](screenshots/exp2-dashboard.png)

## Experiment 3: Database node failure

200 users for 4 minutes. In a second terminal (from `terraform/`), Postgres on node 1 is stopped after 60 s and started again 90 s later:

```bash
locust -f locustfile.py --headless -u 200 -r 20 -t 4m --host $ALB --csv results/exp3b --html results/exp3b.html --only-summary
```

```bash
NODE1=$(terraform output -json db_node_public_ips | tr -d '[]" ' | cut -d, -f1)
sleep 60; ssh -i ~/Downloads/labsuser.pem ec2-user@$NODE1 "sudo docker stop postgres"
sleep 90; ssh -i ~/Downloads/labsuser.pem ec2-user@$NODE1 "sudo docker start postgres"
```

- `exp3*`: first run. Node 1 did not catch up afterwards (`results/exp3-sync-check.txt`, `results/exp3-catchup.txt`) because the sync worker lost its network when Postgres restarted.
- `exp3b*`: run after the fix (sync worker on the host network). All nodes matched afterwards (`results/exp3b-sync-check.txt`).

| First run | After the fix |
|---|---|
| ![](screenshots/exp3-locust.png) | ![](screenshots/exp3b-locust.png) |

![](screenshots/exp3-dashboard.png)
![](screenshots/exp3-db-down-up.png)

## Experiments 4 and 5: Network partition and conflicting updates

Start the load, then the script in a second terminal (from `experiments/`):

```bash
locust -f locustfile.py --headless -u 200 -r 20 -t 5m --host $ALB --csv results/exp4 --html results/exp4.html --only-summary
```

```bash
./partition_aws.sh
```

Results: `results/exp4_divergence.csv` (message count per node about every 3 s), `results/exp4_times.txt`, `results/exp5_subscriptions.txt`

![](screenshots/exp4-locust.png)
![](screenshots/exp4-replication-lag.png)

## Experiment 6: Duplicate messages

```bash
./duplicates_aws.sh
```

Results: `results/exp6_duplicates.txt`

## Charts

```bash
python make_charts.py
```

Writes `charts/exp1-load.png`, `charts/exp2-tasks.png`, `charts/exp3-node-failure.png`, `charts/exp4-partition.png` and the tables in `results/summary.md`.