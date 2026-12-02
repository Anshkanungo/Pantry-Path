variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "cloud_sql_instance" {
  type        = string
  default     = "pantrypath-db"
  description = "The Cloud SQL instance made by infra/bootstrap/<environment>/ (app-database)"
}
