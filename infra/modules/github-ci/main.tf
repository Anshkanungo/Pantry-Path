# What GitHub Actions needs to run an environment's Terraform and deploy to it, kept out
# of the environment's own Terraform (infra/envs/) so `terraform destroy` there never
# locks CI out: the next deploy logs in with this and rebuilds everything.
#
# GitHub's OIDC token is exchanged for short-lived credentials of pp-github-ci, so no
# key is stored anywhere. The provider only accepts tokens from one repository's jobs in
# one GitHub environment (var.github_environment), optionally only from one ref
# (var.github_ref). Each GCP project trusts its own environment, so a staging run can't
# log in to production, and production only accepts main.
#
# pp-github-ci owns its project: it runs `terraform apply` there (IAM, VMs, secrets,
# buckets...) and SSHs to the Airflow VM to deploy.

# Workload identity federation needs these before anything else exists
resource "google_project_service" "ci" {
  for_each = toset([
    "cloudresourcemanager.googleapis.com", # project IAM
    "serviceusage.googleapis.com",         # Terraform enables the other APIs
    "iam.googleapis.com",                  # service accounts, the identity pool
    "iamcredentials.googleapis.com",       # impersonating pp-github-ci
    "sts.googleapis.com",                  # GitHub token exchange
    "storage.googleapis.com",              # Terraform state
  ])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_iam_workload_identity_pool" "github" {
  project                   = var.project_id
  workload_identity_pool_id = "github-ci"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.ci]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  project                            = var.project_id
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-actions"
  display_name                       = "GitHub Actions (${var.github_environment})"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
  attribute_mapping = {
    "google.subject"        = "assertion.sub"
    "attribute.repository"  = "assertion.repository"
    "attribute.ref"         = "assertion.ref"
    "attribute.environment" = "assertion.environment"
  }
  # A job without an environment has no environment claim, so it can't log in either
  attribute_condition = join(" && ", compact([
    "assertion.repository == '${var.github_repository}'",
    "assertion.environment == '${var.github_environment}'",
    var.github_ref == null ? "" : "assertion.ref == '${var.github_ref}'",
  ]))
}

resource "google_service_account" "github_ci" {
  project      = var.project_id
  account_id   = "pp-github-ci"
  display_name = "Pantry Path GitHub CI (Terraform and deploys)"
  depends_on   = [google_project_service.ci]
}

# Workflows from the repository (filtered by the provider's condition) act as it
resource "google_service_account_iam_member" "github_ci_wif" {
  service_account_id = google_service_account.github_ci.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repository}"
}

resource "google_project_iam_member" "github_ci" {
  for_each = toset([
    "roles/owner",                      # Terraform manages everything in the project
    "roles/iap.tunnelResourceAccessor", # SSH to the Airflow VM through IAP
    "roles/compute.osAdminLogin",       # ...with sudo (the deploy script runs docker)
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.github_ci.member
}

# The environment's Terraform state, when it gets its own bucket
resource "google_storage_bucket" "tfstate" {
  count                       = var.state_bucket == null ? 0 : 1
  project                     = var.project_id
  name                        = var.state_bucket
  location                    = var.state_bucket_location
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning {
    enabled = true # every state version, to recover from a bad apply
  }
  lifecycle {
    prevent_destroy = true
  }
  depends_on = [google_project_service.ci]
}
