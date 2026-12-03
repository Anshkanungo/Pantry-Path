# The app's data: Cloud SQL for Postgres (accounts, encrypted preferences, saved lists)
# and the secrets needed to reach and read it. Created by infra/bootstrap/<environment>/,
# like the DVC bucket, so `terraform destroy` of an environment (infra/envs/) leaves
# users' data alone. Who may read which secret is ../app-runtime/, with the environment.
#
# Secrets (Secret Manager), all generated here. They are in Terraform's state too, so the
# state bucket must stay private:
#   pantrypath-db-owner-url         the owner, for the migrations job only
#   pantrypath-db-auth-password     pp_auth's and pp_profile's passwords: the first
#   pantrypath-db-profile-password  migration creates the two users with them (SQL, not
#                                   google_sql_user: those join cloudsqlsuperuser)
#   pantrypath-db-auth-url          the app's two connections (backend/app/db.py)
#   pantrypath-db-profile-url
#   pantrypath-profile-keys         the key that encrypts preferences and lists
#                                   (backend/app/crypto.py). Losing it loses every
#                                   profile: back it up outside this project.
#
# The URLs use the Unix socket Cloud Run mounts at /cloudsql/<connection name>
# (run.googleapis.com/cloudsql-instances in backend/deploy/), so no IP is allowed in.
#
# Stopping it (activation policy NEVER) is done with gcloud by infra-teardown.yml and
# undone by deploy-app.yml, so Terraform ignores that setting.

resource "google_sql_database_instance" "app" {
  name             = var.instance_name
  region           = var.region
  database_version = "POSTGRES_18"

  # Terraform refuses to delete it, and so does the API (deletion_protection_enabled)
  deletion_protection = true

  settings {
    edition           = "ENTERPRISE" # shared-core tiers; Enterprise Plus is the default for 18
    tier              = var.tier
    availability_type = "ZONAL"
    disk_type         = "PD_SSD"
    disk_size         = 10
    disk_autoresize   = true

    deletion_protection_enabled = true

    ip_configuration {
      # A public IP with no authorized networks: only the Cloud SQL connector (Cloud Run's
      # socket, cloud-sql-proxy), which checks IAM, can connect
      ipv4_enabled = true
      ssl_mode     = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled                        = true
      start_time                     = "05:00" # UTC
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = 7
      backup_retention_settings {
        retained_backups = 7
      }
    }

    maintenance_window {
      day          = 7 # Sunday
      hour         = 8 # UTC
      update_track = "stable"
    }
  }

  lifecycle {
    prevent_destroy = true
    # infra-teardown.yml stops it (NEVER) and deploy-app.yml starts it (ALWAYS)
    ignore_changes = [settings[0].activation_policy]
  }
}

resource "google_sql_database" "app" {
  name     = var.database
  instance = google_sql_database_instance.app.name
}

# ---- Users and passwords ----

# Letters and digits only, so they go into the URLs without escaping
resource "random_password" "db" {
  for_each = toset(["owner", "auth", "profile"])
  length   = 32
  special  = false
}

# The owner runs the migrations: it creates the schemas, tables and the two app users
resource "google_sql_user" "owner" {
  name     = var.owner_user
  instance = google_sql_database_instance.app.name
  password = random_password.db["owner"].result
}

# AES-256 key for backend/app/crypto.py: "v1:<base64 of 32 bytes>". To rotate, add a
# secret version "v2:<new>,v1:<old>" by hand (crypto.py: newest first); this resource is
# only the first.
resource "random_bytes" "profile_key" {
  length = 32
  lifecycle {
    prevent_destroy = true # a new key would make every saved profile unreadable
  }
}

locals {
  socket = "/cloudsql/${google_sql_database_instance.app.connection_name}"
  url = { for user, name in {
    owner   = var.owner_user
    auth    = "pp_auth"
    profile = "pp_profile"
  } : user => "postgresql+psycopg://${name}:${random_password.db[user].result}@/${var.database}?host=${local.socket}" }

  secrets = {
    "pantrypath-db-owner-url"        = local.url["owner"]
    "pantrypath-db-auth-password"    = random_password.db["auth"].result
    "pantrypath-db-profile-password" = random_password.db["profile"].result
    "pantrypath-db-auth-url"         = local.url["auth"]
    "pantrypath-db-profile-url"      = local.url["profile"]
    "pantrypath-profile-keys"        = "v1:${random_bytes.profile_key.base64}"
  }
}

resource "google_secret_manager_secret" "app" {
  for_each  = local.secrets
  secret_id = each.key
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "app" {
  for_each    = local.secrets
  secret      = google_secret_manager_secret.app[each.key].id
  secret_data = each.value
}
