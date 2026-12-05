# The model server (Ollama serving the champion model on CPU, ml/serving/): its Cloud Run
# service and settings, its image repository, the repository of champion records, its
# service account and who may call it. Lives with the environment (infra/envs/), so a
# destroy removes it.
#
# Terraform owns the service but not what each release changes: the image (the release in
# .github/workflows/model-pipeline.yml deploys a new one with ml/serving/deploy.sh) and the
# traffic split (rollback.sh sends traffic back to an earlier revision). CI deploys as
# pp-github-ci (../github-ci/), which owns the project: it needs no grant here.

# ---- Repositories ----

resource "google_artifact_registry_repository" "images" {
  repository_id = "pantrypath-model"
  location      = var.region
  format        = "DOCKER"
  description   = "Model-server images (ml/serving/Dockerfile, the weights baked in), tagged with the commit"

  # Each image holds a model (about 3 GB): keep the last 5 to roll back to, drop the rest
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }
  cleanup_policies {
    id     = "delete-old"
    action = "DELETE"
    condition {
      tag_state  = "ANY"
      older_than = "2592000s" # 30 days
    }
  }
}

# One version of the "champion" package per release of a new champion (registry.py);
# rollback.sh restores the second newest. Small files: no cleanup.
resource "google_artifact_registry_repository" "champions" {
  repository_id = "pantrypath-champions"
  location      = var.region
  format        = "GENERIC"
  description   = "Champion records (ml/registry/champion.json), one version per promotion"
}

# ---- Service account ----

resource "google_service_account" "runtime" {
  account_id   = "pp-model-runtime"
  display_name = "Pantry Path model server (Cloud Run service)"
}

resource "google_project_iam_member" "runtime" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.runtime.member
}

# ---- Service ----

# Sized for a 4B model at 4-bit on CPU: about 2.5 GB of weights plus the KV cache
resource "google_cloud_run_v2_service" "model_server" {
  name                = "pantrypath-model-server"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL" # private all the same: callers need an identity token
  deletion_protection = false                 # a destroy of the environment removes it

  template {
    service_account                  = google_service_account.runtime.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = 1      # one generation at a time per instance
    timeout                          = "600s" # a slow CPU reply; below the client's timeout_s

    scaling {
      min_instance_count = var.min_instances # 0 when stopped (teardown's stop)
      max_instance_count = 2
    }

    containers {
      # Only until the first release: deploy.sh sets the champion's image, which
      # Terraform then leaves alone (ignore_changes below)
      image = "us-docker.pkg.dev/cloudrun/container/hello"
      ports {
        name           = "http1"
        container_port = 8080
      }
      resources {
        limits = {
          cpu    = "4"
          memory = "8Gi"
        }
        cpu_idle          = true # CPU only while a request is served: a warm idle instance costs less
        startup_cpu_boost = true
      }
      startup_probe {
        period_seconds    = 5
        failure_threshold = 24 # up to 2 minutes to load the model
        timeout_seconds   = 1
        tcp_socket {
          port = 8080
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image, # each release's image (deploy.sh)
      traffic,                         # rollback.sh's traffic split
      client,                          # set by gcloud on every deploy
      client_version,
    ]
  }
}

# ---- Callers ----

resource "google_cloud_run_v2_service_iam_member" "invoker" {
  for_each = var.invokers
  project  = var.project_id
  location = google_cloud_run_v2_service.model_server.location
  name     = google_cloud_run_v2_service.model_server.name
  role     = "roles/run.invoker"
  member   = each.value
}
