variable "prefix" {
  description = "Resource name prefix from the personal variant."
  type        = string
  default     = "dv-takahindangen-rick-8477"
}

variable "region" {
  description = "AWS region (Learner Lab only allows us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "vpc_cidr" {
  description = "VPC CIDR from the personal variant."
  type        = string
  default     = "10.40.0.0/16"
}

variable "my_ip_cidr" {
  description = "Operator public IP as a /32 CIDR; the only source allowed to use SSH."
  type        = string
}

variable "ssh_public_key" {
  description = "Public SSH key installed on the nodes."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type for both k3s nodes (4 GB RAM for the monitoring stack)."
  type        = string
  default     = "t3.medium"
}

variable "instance_profile" {
  description = "Existing instance profile (Learner Lab cannot create IAM roles)."
  type        = string
  default     = "LabInstanceProfile"
}

variable "adopt_existing_buckets" {
  description = "Read-only verification instead of S3 creation/configuration when reconstructing the Terraform-only bucket entries."
  type        = bool
  default     = false
}
