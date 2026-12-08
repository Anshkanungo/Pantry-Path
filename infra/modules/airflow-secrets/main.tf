# Secrets for Airflow on the VM in Secret Manager. Generated here:
#   airflow-db-password     Postgres (the postgres container and Airflow's connection)
#   airflow-admin-password  the Airflow UI's admin login
#   airflow-fernet-key      encrypts connection passwords and variables in Postgres
#   airflow-jwt-secret      signs tokens between Airflow's components
# data-pipeline/scripts/gcp-compose.sh reads them at deploy time, so they're never in
# the repo. They are in Terraform's state, so the state bucket must stay private.
#
# The two passwords are only applied the first time: Postgres sets its password when it
# initializes an empty data folder, and airflow-init creates the admin user only if it's
# missing. Rotating one means changing it inside Postgres / Airflow as well. Don't
# replace the Fernet key without rotating it in Airflow first: anything encrypted with
# the old key becomes unreadable.

# Letters and digits only, so it can go into Airflow's SQLAlchemy URL without escaping
resource "random_password" "airflow_db" {
  length  = 32
  special = false
}

resource "google_secret_manager_secret" "airflow_db_password" {
  secret_id = "airflow-db-password"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "airflow_db_password" {
  secret      = google_secret_manager_secret.airflow_db_password.id
  secret_data = random_password.airflow_db.result
}

# Letters and digits only: it's passed through Compose, where "$" would need escaping
resource "random_password" "airflow_admin" {
  length  = 24
  special = false
}

resource "google_secret_manager_secret" "airflow_admin_password" {
  secret_id = "airflow-admin-password"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "airflow_admin_password" {
  secret      = google_secret_manager_secret.airflow_admin_password.id
  secret_data = random_password.airflow_admin.result
}

# Fernet keys are 32 random bytes, URL-safe base64 (Terraform gives standard base64)
resource "random_bytes" "airflow_fernet" {
  length = 32
}

resource "google_secret_manager_secret" "airflow_fernet_key" {
  secret_id = "airflow-fernet-key"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "airflow_fernet_key" {
  secret      = google_secret_manager_secret.airflow_fernet_key.id
  secret_data = replace(replace(random_bytes.airflow_fernet.base64, "+", "-"), "/", "_")
}

resource "random_password" "airflow_jwt" {
  length  = 64
  special = false
}

resource "google_secret_manager_secret" "airflow_jwt_secret" {
  secret_id = "airflow-jwt-secret"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "airflow_jwt_secret" {
  secret      = google_secret_manager_secret.airflow_jwt_secret.id
  secret_data = random_password.airflow_jwt.result
}

# ---- Store API keys: created empty, values added by hand ----
#
# The request flow's store APIs (data-pipeline/src/pantrypath_pipeline/providers/):
#   kroger-client-id, kroger-client-secret   Kroger Products and Locations API (free app at
#                                            developer.kroger.com)
#   redcircle-api-key                        RedCircle, the Target fallback (paid credits)
# These come from outside, so Terraform only creates the secrets, with no version: the
# keys never pass through Terraform or its state. Add or rotate a value with
#   printf '%s' "$KEY" | gcloud secrets versions add kroger-client-id --data-file=- --project <project>
# then re-run scripts/gcp-compose.sh up -d on the VM (containers keep the values they were
# created with). Optional: without a version, the batch pipeline still runs and only
# requests fail (gcp-compose.sh warns).
#
# The app's live mode reads the same secrets (envs/: store_secret_ids of app-runtime); its
# next deploy picks up a new value (backend/deploy/deploy.sh).

resource "google_secret_manager_secret" "store_api" {
  for_each  = toset(["kroger-client-id", "kroger-client-secret", "redcircle-api-key"])
  secret_id = each.key
  replication {
    auto {}
  }
}

# ---- The hosted LLM's API key: made by hand with its value, then managed here ----
#
#   llm-api-key   the Anthropic (Claude) API key: the app's "Ask a stronger model" and, with
#                 app_a1/a2/a3_model = "api", A1, A2 and A3 (docs/deployment.md, "A hosted LLM")
# Unlike the store keys, it's created by hand with its first version and then imported
# (envs/production/imports.tf): the app's revision points at it, and a revision that
# points at a secret with no version fails to deploy. Terraform manages only the secret,
# never its versions, so the key isn't in Terraform's state. Rotate it with
#   printf '%s' "$KEY" | gcloud secrets versions add llm-api-key --data-file=- --project <project>
# then redeploy the app.
#
# Not in secret_ids, so the Airflow VM gets no access to it: the pipeline doesn't read it there.

resource "google_secret_manager_secret" "llm_api_key" {
  secret_id = "llm-api-key"
  replication {
    auto {}
  }
}
