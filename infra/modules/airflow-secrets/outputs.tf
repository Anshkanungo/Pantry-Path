output "secret_ids" {
  description = "Secret Manager IDs by role, for granting access (values stay in state only)"
  value = {
    db_password          = google_secret_manager_secret.airflow_db_password.id
    admin_password       = google_secret_manager_secret.airflow_admin_password.id
    fernet_key           = google_secret_manager_secret.airflow_fernet_key.id
    jwt_secret           = google_secret_manager_secret.airflow_jwt_secret.id
    kroger_client_id     = google_secret_manager_secret.store_api["kroger-client-id"].id
    kroger_client_secret = google_secret_manager_secret.store_api["kroger-client-secret"].id
    redcircle_api_key    = google_secret_manager_secret.store_api["redcircle-api-key"].id
  }
}

output "llm_api_key_secret" {
  description = "Name of the hosted LLM's key secret (llm-api-key), created empty"
  value       = google_secret_manager_secret.llm_api_key.secret_id
}
