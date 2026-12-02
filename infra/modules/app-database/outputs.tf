output "instance" {
  value = {
    name            = google_sql_database_instance.app.name
    connection_name = google_sql_database_instance.app.connection_name
    database        = google_sql_database.app.name
  }
}

output "secret_ids" {
  description = "Secret Manager IDs by name, for granting access (values stay in state only)"
  value       = { for name, secret in google_secret_manager_secret.app : name => secret.id }
}
