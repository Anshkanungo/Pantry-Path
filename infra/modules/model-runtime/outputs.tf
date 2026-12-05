output "deploy" {
  description = "What the model pipeline's release needs (model-pipeline.yml reads it)"
  value = {
    region             = var.region
    docker_repository  = google_artifact_registry_repository.images.repository_id
    generic_repository = google_artifact_registry_repository.champions.repository_id
    service            = "pantrypath-model-server" # made by ml/serving/deploy.sh
    service_account    = google_service_account.runtime.email
  }
}
