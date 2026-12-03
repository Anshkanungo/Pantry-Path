output "deploy" {
  description = "What backend/deploy/deploy.sh needs (deploy-app.yml reads it)"
  value = {
    region                  = var.region
    image_repository        = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.app.repository_id}"
    cloud_sql_instance      = data.google_sql_database_instance.app.connection_name
    app_service_account     = google_service_account.app.email
    migrate_service_account = google_service_account.migrate.email
  }
}
