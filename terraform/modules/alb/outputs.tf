output "target_group_arn" {
  value = aws_lb_target_group.this.arn
}

output "alb_dns_name" {
  value = aws_lb.this.dns_name
}

output "alb_arn_suffix" {
  value = aws_lb.this.arn_suffix
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.this.arn_suffix
}

output "gateway_target_group_arn" {
  value = aws_lb_target_group.gateway.arn
}

output "web_target_group_arn" {
  value = aws_lb_target_group.web.arn
}
