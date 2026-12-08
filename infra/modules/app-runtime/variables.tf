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

# ---- Optional hosted LLM (backend/app/stronger_model.py) ----

variable "llm_api_key_secret" {
  type        = string
  default     = ""
  description = "Live mode: the Secret Manager secret holding a hosted LLM's API key (e.g. llm-api-key), made by hand with its value first. Empty: no hosted model (\"Ask a stronger model\" is off, A3 stays local)"
}

variable "llm_provider" {
  type        = string
  default     = ""
  description = "LLM_PROVIDER: anthropic (Claude, the project's provider); empty guesses it from the key"
}

variable "llm_model" {
  type        = string
  default     = ""
  description = "LLM_MODEL, e.g. claude-haiku-5-5; empty uses the data pipeline's default (claude-opus-5-5)"
}

variable "a1_model" {
  type        = string
  default     = "local"
  description = "PANTRYPATH_A1_MODEL: local (A1, which reads the chat, on the model server) or api (on the hosted LLM; needs llm_api_key_secret)"
  validation {
    condition     = contains(["local", "api"], var.a1_model)
    error_message = "a1_model must be local or api."
  }
}

variable "a2_model" {
  type        = string
  default     = "local"
  description = "PANTRYPATH_A2_MODEL: local (A2 and the guided dish plan on the model server) or api (on the hosted LLM; needs llm_api_key_secret)"
  validation {
    condition     = contains(["local", "api"], var.a2_model)
    error_message = "a2_model must be local or api."
  }
}

variable "a3_model" {
  type        = string
  default     = "local"
  description = "PANTRYPATH_A3_MODEL: local (A3 on the model server) or api (A3 on the hosted LLM; needs llm_api_key_secret)"
  validation {
    condition     = contains(["local", "api"], var.a3_model)
    error_message = "a3_model must be local or api."
  }
}
