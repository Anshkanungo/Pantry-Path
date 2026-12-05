variable "project_id" {
  type = string
}

variable "github_repository" {
  type        = string
  description = "owner/name of the GitHub repository whose jobs may read the bucket"
}

variable "bucket" {
  type        = string
  description = "Name of the DVC bucket to read"
}
