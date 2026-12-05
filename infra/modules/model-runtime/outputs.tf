output "deploy" {
  description = "What the model pipeline's release needs (model-pipeline.yml reads it)"
  value = {
    region             = var.region         # the repositories
    service_region     = var.service_region # the Cloud Run service
    docker_repository  = google_artifact_registry_repository.images.repository_id
    generic_repository = google_artifact_registry_repository.champions.repository_id
    service            = google_cloud_run_v2_service.model_server.name
    url                = google_cloud_run_v2_service.model_server.uri
    service_account    = google_service_account.runtime.email
  }
}
