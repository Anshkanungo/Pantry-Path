# What the model server (Ollama serving the champion model on CPU, ml/serving/) runs with:
# its image repository, the repository of champion records, its service account and who
# may call it. Lives with the environment (infra/envs/), so a destroy removes it.
#
# The Cloud Run service isn't a Terraform resource: the release in
# .github/workflows/model-pipeline.yml (ml/serving/deploy.sh) creates or updates it with
# each image, like backend/deploy/deploy.sh does for the app. infra-teardown.yml deletes
# it before a destroy. CI deploys as pp-github-ci (../github-ci/), which owns the project:
# it needs no grant here.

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

# ---- Callers ----

# The service is private (callers need an identity token). It isn't in Terraform, so its
# callers are granted on the project; the only other Cloud Run service is the app itself.
resource "google_project_iam_member" "invoker" {
  for_each = var.invokers
  project  = var.project_id
  role     = "roles/run.invoker"
  member   = each.value
}
