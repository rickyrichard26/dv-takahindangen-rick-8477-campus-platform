data "aws_caller_identity" "current" {}

variable "backup_retention_days" {
  description = "Days before backup objects expire (personal variant)."
  type        = number
  default     = 7
}

# ---------------------------------------------------------------- registry
resource "aws_ecr_repository" "app" {
  name                 = "${var.prefix}-app"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # lets terraform destroy remove a repository that holds images

  image_scanning_configuration {
    scan_on_push = true
  }

  # trivy:ignore:AVD-AWS-0033 -- AES256 is enough for the lab; a customer-managed KMS key is out of scope
  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = { Name = "${var.prefix}-ecr" }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 30 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 30
      }
      action = { type = "expire" }
    }]
  })
}

# ------------------------------------------------------- secret placeholders
# Real values are set outside Terraform (aws ssm put-parameter --overwrite) and are
# never in git. NOTE: after a refresh the local state file holds the current values,
# so terraform.tfstate must stay local and out of git.
locals {
  secret_names = [
    "db/root_password",
    "db/admin_password",
    "db/app_rw_password",
    "db/app_ro_password",
    "db/backup_password",
    "app/secret_key",
  ]
}

resource "aws_ssm_parameter" "secret" {
  for_each = toset(local.secret_names)

  name        = "/${var.prefix}/${each.key}"
  description = "Secret placeholder, real value set outside Terraform"
  type        = "SecureString"
  value       = "CHANGE_ME_AFTER_APPLY"

  lifecycle {
    ignore_changes = [value]
  }

  tags = { Name = "${var.prefix}-${replace(each.key, "/", "-")}" }
}

# ------------------------------------------------------------------ outputs
output "ecr_repository_url" {
  description = "ECR repository URL for docker push."
  value       = aws_ecr_repository.app.repository_url
}

output "backup_bucket" {
  description = "S3 bucket for database backups."
  value       = terraform_data.backup_bucket.input.bucket
}

output "secret_parameter_names" {
  description = "SSM parameter names (values are not shown here)."
  value       = [for p in aws_ssm_parameter.secret : p.name]
}
