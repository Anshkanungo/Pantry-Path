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

variable "network_name" {
  type        = string
  description = "VPC network the app's outgoing traffic goes through (../network/)"
}

variable "subnetwork_name" {
  type = string
}

variable "mode" {
  type        = string
  default     = "demo"
  description = "demo (canned data) or live (stores, the model server)"
  validation {
    condition     = contains(["demo", "live"], var.mode)
    error_message = "mode must be demo or live."
  }
}

variable "model_server_url" {
  type        = string
  default     = ""
  description = "Live mode: the model server's URL (../model-runtime/); empty in demo mode"
}

variable "user_agent" {
  type        = string
  default     = ""
  description = "User agent sent to Open Food Facts and Nominatim; empty for the pipeline's default"
}
