# Learner Lab doesn't allow creating IAM roles, so ECS and EC2 use the existing LabRole
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}