# What the app (one Cloud Run service: backend API + React app) runs with: its image
# repository and two service accounts, each reading only its own secrets. Lives with the
# environment (infra/envs/), so a destroy removes it; the database and the secrets
# themselves are in ../app-database/ (infra/bootstrap/), and outlive it.
#
# The Cloud Run service and the migrations job aren't Terraform resources: the deploy
# (backend/deploy/deploy.sh, run by .github/workflows/deploy-app.yml) creates or updates
# them with each image. infra-teardown.yml deletes them before a destroy. (The model
# server's service is in Terraform: ../model-runtime/.)

data "google_sql_database_instance" "app" {
  name = var.cloud_sql_instance
}

# ---- Images ----

resource "google_artifact_registry_repository" "app" {
  repository_id = "pantrypath-app"
  location      = var.region
  format        = "DOCKER"
  description   = "Pantry Path app images (backend/Dockerfile), tagged with the commit"

  # A deploy is one image per commit: keep the last 10 to roll back to, drop the rest
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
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

# ---- Service accounts ----

resource "google_service_account" "app" {
  account_id   = "pp-app"
  display_name = "Pantry Path app (Cloud Run service)"
}

resource "google_service_account" "migrate" {
  account_id   = "pp-app-migrate"
  display_name = "Pantry Path database migrations (Cloud Run job)"
}

locals {
  members = {
    app     = google_service_account.app.member
    migrate = google_service_account.migrate.member
  }
  # Who reads which secret (names from ../app-database/). The app can't read the owner's
  # URL; the migrations job can't read the app's URLs or the encryption key.
  secrets = {
    app     = ["pantrypath-db-auth-url", "pantrypath-db-profile-url", "pantrypath-profile-keys"]
    migrate = ["pantrypath-db-owner-url", "pantrypath-db-auth-password", "pantrypath-db-profile-password"]
  }
  secret_readers = merge([
    for account, names in local.secrets : {
      for name in names : "${account}/${name}" => { member = local.members[account], secret = name }
    }
  ]...)
}

resource "google_project_iam_member" "runtime" {
  for_each = {
    for pair in setproduct(keys(local.members), [
      "roles/cloudsql.client", # the /cloudsql socket
      "roles/logging.logWriter",
      "roles/monitoring.metricWriter",
    ]) : "${pair[0]}/${pair[1]}" => { member = local.members[pair[0]], role = pair[1] }
  }
  project = var.project_id
  role    = each.value.role
  member  = each.value.member
}

resource "google_secret_manager_secret_iam_member" "runtime" {
  for_each  = local.secret_readers
  secret_id = "projects/${var.project_id}/secrets/${each.value.secret}"
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value.member
}

# The store API keys for live mode (Kroger, RedCircle), shared with the Airflow VM: the
# secrets are in ../airflow-secrets/ and get their values by hand. Only the app reads them.
resource "google_secret_manager_secret_iam_member" "app_store_keys" {
  for_each  = var.store_secret_ids
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.app.member
}
