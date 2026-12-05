output "deploy" {
  description = "What backend/deploy/deploy.sh needs (deploy-app.yml reads it)"
  value = {
    region           = var.region
    image_repository = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.app.repository_id}"
    service          = google_cloud_run_v2_service.app.name
    migrate_job      = google_cloud_run_v2_job.migrate.name
    url              = google_cloud_run_v2_service.app.uri
    # For granting it access elsewhere (the model server's callers)
    app_service_account = google_service_account.app.email
  }
}
