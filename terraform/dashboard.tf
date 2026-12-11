locals {
  cluster        = module.ecs.cluster_name
  service        = module.ecs.service_name
  alb            = module.alb.alb_arn_suffix
  tg             = module.alb.target_group_arn_suffix
  db_ids         = module.db_nodes.instance_ids
  log_group      = module.logging.log_group_name
  sync_log_group = module.db_nodes.syncer_log_group # null when sync CloudWatch logs are off
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.service_name}-dashboard"

  dashboard_body = jsonencode({
    widgets = concat([
      {
        type = "metric", x = 0, y = 0, width = 8, height = 6
        properties = {
          title  = "ECS CPU / memory"
          region = var.aws_region, view = "timeSeries", period = 60, stat = "Average"
          metrics = [
            ["AWS/ECS", "CPUUtilization", "ClusterName", local.cluster, "ServiceName", local.service, { label = "CPU %" }],
            ["AWS/ECS", "MemoryUtilization", "ClusterName", local.cluster, "ServiceName", local.service, { label = "Memory %" }]
          ]
        }
      },
      {
        type = "metric", x = 8, y = 0, width = 8, height = 6
        properties = {
          title  = "ALB response time (s)"
          region = var.aws_region, view = "timeSeries", period = 60
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.alb, { stat = "p50", label = "p50" }],
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.alb, { stat = "p95", label = "p95" }],
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.alb, { stat = "p99", label = "p99" }]
          ]
        }
      },
      {
        type = "metric", x = 16, y = 0, width = 8, height = 6
        properties = {
          title  = "ALB requests, 4xx, 5xx"
          region = var.aws_region, view = "timeSeries", period = 60, stat = "Sum"
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", local.alb, { label = "requests" }],
            ["AWS/ApplicationELB", "HTTPCode_Target_4XX_Count", "LoadBalancer", local.alb, { label = "4xx" }],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", local.alb, { label = "5xx (API)" }],
            ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", local.alb, { label = "5xx (ALB)" }]
          ]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 8, height = 6
        properties = {
          title  = "Healthy API tasks"
          region = var.aws_region, view = "timeSeries", period = 60, stat = "Minimum"
          metrics = [
            ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", local.tg, "LoadBalancer", local.alb, { label = "healthy" }],
            ["AWS/ApplicationELB", "UnHealthyHostCount", "TargetGroup", local.tg, "LoadBalancer", local.alb, { label = "unhealthy" }]
          ]
        }
      },
      {
        type = "metric", x = 8, y = 6, width = 8, height = 6
        properties = {
          title   = "DB node CPU %"
          region  = var.aws_region, view = "timeSeries", period = 60, stat = "Average"
          metrics = [for i, id in local.db_ids : ["AWS/EC2", "CPUUtilization", "InstanceId", id, { label = "db-${i + 1}" }]]
        }
      },
      {
        type = "metric", x = 16, y = 6, width = 8, height = 6
        properties = {
          title  = "DB node network (bytes)"
          region = var.aws_region, view = "timeSeries", period = 60, stat = "Sum"
          metrics = concat(
            [for i, id in local.db_ids : ["AWS/EC2", "NetworkIn", "InstanceId", id, { label = "db-${i + 1} in" }]],
            [for i, id in local.db_ids : ["AWS/EC2", "NetworkOut", "InstanceId", id, { label = "db-${i + 1} out" }]]
          )
        }
      },
      {
        type = "log", x = 0, y = 12, width = 12, height = 6
        properties = {
          title  = "API errors by route and status"
          region = var.aws_region, view = "table"
          query  = "SOURCE '${local.log_group}' | filter status >= 400 | stats count(*) as errors by route, status | sort errors desc"
        }
      },
      {
        type = "log", x = 12, y = 12, width = 12, height = 6
        properties = {
          title  = "API latency per route (ms)"
          region = var.aws_region, view = "table"
          query  = "SOURCE '${local.log_group}' | filter ispresent(route) | stats count(*) as requests, pct(duration_ms, 50) as p50, pct(duration_ms, 95) as p95, pct(duration_ms, 99) as p99 by route"
        }
      },
      {
        # when each API task saw a DB node go down or come back
        type = "log", x = 0, y = 18, width = 24, height = 6
        properties = {
          title  = "DB node down / up, as seen by the API"
          region = var.aws_region, view = "table"
          query  = "SOURCE '${local.log_group}' | filter msg like /db node (down|up|marked down)/ | sort @timestamp desc | display @timestamp, msg, node, err, @logStream | limit 50"
        }
      }
      ],
      # Replication lag from the sync workers' replication_lag log lines: time from a
      # row's original write to its arrival on another node (messages and rooms only).
      # Spikes after a partition are expected; they last about as long as the partition did.
      [for lg in compact([local.sync_log_group]) : {
        type = "log", x = 0, y = 24, width = 24, height = 6
        properties = {
          title  = "Replication lag (ms)"
          region = var.aws_region, view = "timeSeries"
          query  = "SOURCE '${lg}' | filter @message like /replication_lag/ | parse @message /table=(?<table>\\S+) peer=(?<peer>\\d+) rows=(?<rows>\\d+) max_ms=(?<max_ms>\\d+) avg_ms=(?<avg_ms>\\d+)/ | stats max(max_ms) as max_lag_ms, avg(avg_ms) as avg_lag_ms by bin(1m)"
        }
      }]
    )
  })
}