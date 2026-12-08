# What the app (one Cloud Run service: backend API + React app) runs with: the service and
# its settings, the migrations job, its image repository and two service accounts, each
# reading only its own secrets. Lives with the environment (infra/envs/), so a destroy
# removes it; the database and the secrets themselves are in ../app-database/
# (infra/bootstrap/), and outlive it.
#
# Terraform owns the service and the job but not what each deploy or teardown changes:
# the image (backend/deploy/deploy.sh, run by .github/workflows/deploy-app.yml, deploys a
# new one), the traffic split (deploy.sh's rollback) and whether the app runs (its minimum
# instances: infra-teardown.yml's stop scales it to zero, the next deploy back to one).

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

# The optional hosted LLM's key (llm_secret_env below): a secret made by hand
resource "google_secret_manager_secret_iam_member" "app_llm_key" {
  for_each  = local.llm_secret_env
  secret_id = "projects/${var.project_id}/secrets/${each.value}"
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.app.member
}

# The store API keys for live mode (Kroger, RedCircle), shared with the Airflow VM: the
# secrets are in ../airflow-secrets/ and get their values by hand. Only the app reads them.
resource "google_secret_manager_secret_iam_member" "app_store_keys" {
  for_each  = var.store_secret_ids
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.app.member
}

# ---- The service ----

locals {
  # The store API keys, as live mode reads them (env name => secret name). Only wired in
  # live mode: Cloud Run refuses a revision that references a secret without a value, and
  # the values are added by hand (../airflow-secrets/).
  store_secret_env = var.mode != "live" ? {} : {
    for role, id in var.store_secret_ids : upper(role) => element(split("/", id), 3)
  }
  # The optional hosted LLM's key (live mode, llm_api_key_secret set). Unlike the store
  # keys, Terraform doesn't create this secret: it's made by hand with its value first, so
  # a revision never points at an empty secret (docs/deployment.md, "A hosted LLM").
  llm_secret_env = var.mode == "live" && var.llm_api_key_secret != "" ? {
    LLM_API_KEY = var.llm_api_key_secret
  } : {}
  app_secret_env = {
    PANTRYPATH_DB_AUTH_URL    = "pantrypath-db-auth-url"
    PANTRYPATH_DB_PROFILE_URL = "pantrypath-db-profile-url"
    PANTRYPATH_PROFILE_KEYS   = "pantrypath-profile-keys"
  }
  migrate_secret_env = {
    PANTRYPATH_DB_OWNER_URL = "pantrypath-db-owner-url"
    # Read only by the first migration (0001), which creates pp_auth and pp_profile with
    # these passwords; the app's URLs carry the same ones
    PANTRYPATH_DB_AUTH_PASSWORD    = "pantrypath-db-auth-password"
    PANTRYPATH_DB_PROFILE_PASSWORD = "pantrypath-db-profile-password"
  }
  # Until the first deploy: deploy.sh sets the app's image, which Terraform then leaves
  # alone (ignore_changes). It answers every path, /api/health included.
  placeholder_image = "us-docker.pkg.dev/cloudrun/container/hello"
}

# Exactly one instance, CPU always allocated:
#   - chats, search jobs and failed-login counts live in the process's memory, so a second
#     instance would have its own (backend/README.md, Limits)
#   - searches run in a background thread after the response is sent, which needs CPU
#     outside requests (cpu_idle = false is instance-based billing)
# A new revision replaces the instance, so a deploy (or a change here) ends every open chat.
resource "google_cloud_run_v2_service" "app" {
  name                = "pantrypath-app"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false # a destroy of the environment removes it

  template {
    service_account                  = google_service_account.app.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = 40
    timeout                          = "300s" # searches are polled (GET /api/jobs/{id}), not held open

    scaling {
      min_instance_count = 1 # teardown's stop sets 0, the next deploy 1 (ignore_changes)
      max_instance_count = 1
    }

    # All outgoing traffic through the VPC, out of its Cloud NAT's static IP
    # (../network/): Kroger's API refuses Cloud Run's shared addresses
    vpc_access {
      egress = "ALL_TRAFFIC"
      network_interfaces {
        network    = var.network_name
        subnetwork = var.subnetwork_name
      }
    }

    # A Unix socket at /cloudsql/<connection name>, which the database URLs use
    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [data.google_sql_database_instance.app.connection_name]
      }
    }

    containers {
      image = local.placeholder_image
      ports {
        name           = "http1"
        container_port = 8080
      }
      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }

      env {
        name  = "PANTRYPATH_MODE"
        value = var.mode
      }
      env {
        name  = "PANTRYPATH_SECURE_COOKIES" # served over HTTPS only
        value = "true"
      }
      # Live mode (unused in demo mode): the model server, with ID tokens minted from the
      # app's account (run.invoker on the model server: ../model-runtime/)
      env {
        name  = "MODEL_SERVER_URL"
        value = var.model_server_url
      }
      env {
        name  = "MODEL_SERVER_AUTH"
        value = "google"
      }
      env {
        name  = "APP_USER_AGENT" # empty: the pipeline's default user agent
        value = var.user_agent
      }
      # The optional hosted LLM: "Ask a stronger model" whenever its key is set, and A1, A2
      # and A3 on it too with a1/a2/a3_model = "api" (backend/app/stronger_model.py)
      env {
        name  = "PANTRYPATH_A1_MODEL"
        value = var.a1_model
      }
      env {
        name  = "PANTRYPATH_A2_MODEL"
        value = var.a2_model
      }
      env {
        name  = "PANTRYPATH_A3_MODEL"
        value = var.a3_model
      }
      env {
        name  = "LLM_PROVIDER"
        value = var.llm_provider
      }
      env {
        name  = "LLM_MODEL"
        value = var.llm_model
      }
      dynamic "env" {
        for_each = merge(local.app_secret_env, local.store_secret_env, local.llm_secret_env)
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value
              version = "latest"
            }
          }
        }
      }

      resources {
        limits = {
          cpu = "1"
          # Live mode: the champion's clients, the allergen snapshot and the model reply
          # caches, which Cloud Run keeps in memory
          memory = "2Gi"
        }
        cpu_idle          = false
        startup_cpu_boost = true
      }

      # /api/health answers only once startup has connected to both database users, so a
      # wrong URL or a stopped database fails the revision instead of serving
      startup_probe {
        period_seconds    = 5
        timeout_seconds   = 3
        failure_threshold = 24 # up to 2 minutes
        http_get {
          path = "/api/health"
          port = 8080
        }
      }
      liveness_probe {
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
        http_get {
          path = "/api/health"
          port = 8080
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,           # each deploy's image (deploy.sh)
      template[0].scaling[0].min_instance_count, # teardown's stop and the next deploy
      traffic,                                   # deploy.sh's rollback
      client,                                    # set by gcloud on every deploy
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.runtime,
    google_secret_manager_secret_iam_member.app_store_keys,
    google_secret_manager_secret_iam_member.app_llm_key,
  ]
}

# Anyone may open the app; the API has its own logins. An organization policy that
# restricts allUsers (domain-restricted sharing) makes this fail.
resource "google_cloud_run_v2_service_iam_member" "public" {
  project  = var.project_id
  location = google_cloud_run_v2_service.app.location
  name     = google_cloud_run_v2_service.app.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# ---- The migrations job ----

# `alembic upgrade head` as the database owner, from the same image as the app. deploy.sh
# runs it before each new revision, so the app never starts against tables older than its
# code. Only this job's account can read the owner's URL and the app users' passwords.
resource "google_cloud_run_v2_job" "migrate" {
  name                = "pantrypath-migrate"
  location            = var.region
  deletion_protection = false

  template {
    task_count  = 1
    parallelism = 1
    template {
      service_account       = google_service_account.migrate.email
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"
      max_retries           = 0
      timeout               = "600s"

      volumes {
        name = "cloudsql"
        cloud_sql_instance {
          instances = [data.google_sql_database_instance.app.connection_name]
        }
      }

      containers {
        image   = local.placeholder_image
        command = ["alembic"]
        args    = ["upgrade", "head"]
        volume_mounts {
          name       = "cloudsql"
          mount_path = "/cloudsql"
        }
        dynamic "env" {
          for_each = local.migrate_secret_env
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
        resources {
          limits = {
            cpu    = "1"
            memory = "512Mi"
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image, # each deploy's image (deploy.sh)
      client,
      client_version,
    ]
  }

  depends_on = [google_secret_manager_secret_iam_member.runtime]
}
