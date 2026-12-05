# Read-only access to a DVC bucket for GitHub Actions jobs on any branch of one repository,
# including pull requests from it: the model pipeline's `evaluate` job pulls the dish
# catalog with this. Unlike ../github-ci/ (owner of the project, main and the production
# environment only), the account can only read the bucket.
#
# It has its own identity pool on purpose. A pool-wide binding such as github-ci's
# (principalSet .../attribute.repository/<repo>) admits tokens from every provider in that
# pool, so a looser provider added there would let any branch act as pp-github-ci.
#
# Pull requests from forks get no OIDC token from GitHub, so they can't log in.

resource "google_iam_workload_identity_pool" "reader" {
  project                   = var.project_id
  workload_identity_pool_id = "github-dvc-read"
  display_name              = "GitHub Actions (DVC read)"
}

resource "google_iam_workload_identity_pool_provider" "reader" {
  project                            = var.project_id
  workload_identity_pool_id          = google_iam_workload_identity_pool.reader.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-actions"
  display_name                       = "GitHub Actions (any branch)"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  attribute_condition = "assertion.repository == '${var.github_repository}'"
}

resource "google_service_account" "reader" {
  project      = var.project_id
  account_id   = "pp-github-dvc-read"
  display_name = "Pantry Path GitHub CI (DVC read only)"
}

resource "google_service_account_iam_member" "reader_wif" {
  service_account_id = google_service_account.reader.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.reader.name}/attribute.repository/${var.github_repository}"
}

# The whole bucket: DVC lists the remote, and listing is bucket-wide anyway
resource "google_storage_bucket_iam_member" "reader" {
  bucket = var.bucket
  role   = "roles/storage.objectViewer"
  member = google_service_account.reader.member
}
