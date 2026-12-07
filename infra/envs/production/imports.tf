# Secrets made by hand with their first value, then managed by Terraform. An import block
# does nothing once the resource is in state.

# The hosted LLM's key (../../modules/airflow-secrets/, docs/deployment.md "A hosted LLM")
import {
  to = module.airflow_secrets.google_secret_manager_secret.llm_api_key
  id = "projects/${var.project_id}/secrets/llm-api-key"
}
