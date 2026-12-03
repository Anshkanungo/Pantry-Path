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

variable "store_secret_ids" {
  type        = map(string)
  default     = {}
  description = "Store API key secrets (../airflow-secrets/) the app may read for live mode, by role"
}
