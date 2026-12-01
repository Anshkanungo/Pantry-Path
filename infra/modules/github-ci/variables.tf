variable "project_id" {
  type = string
}

variable "github_repository" {
  type        = string
  description = "owner/name of the GitHub repository allowed to run Terraform and deploy"
}

variable "github_environment" {
  type        = string
  description = "GitHub Actions environment whose jobs may log in (e.g. production, staging)"
}

variable "github_ref" {
  type        = string
  default     = null
  description = "Only this Git ref may log in (e.g. refs/heads/main); null allows any branch"
}

variable "state_bucket" {
  type        = string
  default     = null
  description = "Create this bucket for the environment's Terraform state; null to skip"
}

variable "state_bucket_location" {
  type    = string
  default = "us-east1"
}
