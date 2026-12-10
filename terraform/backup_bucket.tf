# The Learner Lab service control policy denies s3:GetBucketObjectLockConfiguration,
# which the aws_s3_bucket resource always reads after creating a bucket, so the
# bucket is created and configured through the AWS CLI instead (see docs/adr).
locals {
  backup_bucket_name = "${var.prefix}-backups-${data.aws_caller_identity.current.account_id}"
}

resource "terraform_data" "backup_bucket" {
  triggers_replace = [local.backup_bucket_name, var.backup_retention_days]

  input = {
    bucket = local.backup_bucket_name
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-SCRIPT
      set -euo pipefail
      B='${local.backup_bucket_name}'
      aws s3api head-bucket --bucket "$B" 2>/dev/null || aws s3api create-bucket --bucket "$B" --region ${var.region}
      aws s3api put-public-access-block --bucket "$B" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
      aws s3api put-bucket-encryption --bucket "$B" --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
      aws s3api put-bucket-lifecycle-configuration --bucket "$B" --lifecycle-configuration '{"Rules":[{"ID":"expire-old-backups","Status":"Enabled","Filter":{},"Expiration":{"Days":${var.backup_retention_days}},"AbortIncompleteMultipartUpload":{"DaysAfterInitiation":1}}]}'
    SCRIPT
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["/bin/bash", "-c"]
    command     = "aws s3 rb s3://${self.input.bucket} --force"
  }
}
