# Learner Lab denies s3:GetBucketObjectLockConfiguration, which the regular
# aws_s3_bucket resource reads. Use the same reviewed CLI workaround as backups.
# Deliberately no destroy provisioner: attachment data must not be deleted by
# infrastructure replacement or Terraform destroy.
locals {
  files_bucket_name = "${var.prefix}-files-${data.aws_caller_identity.current.account_id}"
}

resource "terraform_data" "files_bucket" {
  triggers_replace = [local.files_bucket_name]
  input = {
    bucket = local.files_bucket_name
    region = var.region
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    working_dir = path.module
    command     = var.adopt_existing_buckets ? "bash ../ops/verify-existing-buckets.sh files" : "bash ../ops/ensure-files-bucket.sh --apply"
    environment = {
      PREFIX     = var.prefix
      AWS_REGION = var.region
    }
  }
}

output "files_bucket" {
  description = "Private shared S3 bucket for application attachments."
  value       = terraform_data.files_bucket.input.bucket
}
