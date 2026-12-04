resource "aws_ecr_repository" "this" {
  name = var.repository_name

  # lets terraform destroy remove the repo even if it still has images
  force_delete = true
}