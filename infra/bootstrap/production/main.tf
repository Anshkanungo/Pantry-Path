# What outlives ../../envs/production/: CI's ways in (GitHub's logins and their accounts),
# the environment's Terraform state, its DVC bucket and the app's database. Applied by hand, rarely; nothing
# in CI changes it, and destroying the environment leaves it alone.

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Production's state bucket (made by hand), which holds every bootstrap state
  backend "gcs" {
    bucket = "arched-catwalk-516022-d2-tfstate"
    prefix = "bootstrap/production"
  }
}

provider "google" {
  project = "arched-catwalk-516022-d2"
}

module "github_ci" {
  source             = "../../modules/github-ci"
  project_id         = "arched-catwalk-516022-d2"
  github_repository  = "Khushal070/Pantry-Path"
  github_environment = "production"
  github_ref         = "refs/heads/main" # production deploys main only
  state_bucket       = null              # its state bucket predates this and was made by hand
}

# The pipeline's DVC remote: the "production" remote in .dvc/config. Its VM's access to it
# is in ../../envs/production/ (modules/dvc-access).
module "dvc_bucket" {
  source       = "../../modules/dvc-bucket"
  name         = "arched-catwalk-516022-d2-dvc"
  location     = "us-east1"
  environments = ["production"]
  depends_on   = [module.github_ci] # the Storage API
}

# The bucket was made by ../../envs/production/ at first (2026-11-30); this takes it over
# (that root's moved.tf lets go of it). A no-op once it's in this state.
import {
  to = module.dvc_bucket.google_storage_bucket.dvc
  id = "arched-catwalk-516022-d2-dvc"
}

output "dvc_remotes" {
  value = module.dvc_bucket.remotes
}

# Read-only access to the DVC bucket for CI on any branch: the model pipeline's `evaluate`
# job pulls the dish catalog with it. Here rather than in ../../envs/production/, so CI
# can still read the data while the environment is torn down.
module "github_dvc_reader" {
  source            = "../../modules/github-dvc-reader"
  project_id        = "arched-catwalk-516022-d2"
  github_repository = "Khushal070/Pantry-Path"
  bucket            = module.dvc_bucket.bucket
  depends_on        = [module.github_ci] # the IAM and STS APIs
}

# .github/workflows/model-pipeline.yml (the evaluate job) has these two values
output "github_dvc_reader" {
  value = {
    workload_identity_provider = module.github_dvc_reader.workload_identity_provider
    service_account            = module.github_dvc_reader.service_account_email
  }
}

# The app's database (Cloud SQL) and its secrets: accounts, encrypted preferences and
# saved lists outlive a destroy of ../../envs/production/, which holds the app's access to them
# (modules/app-runtime).
module "app_services" {
  source = "../../modules/project-services"
  services = [
    "sqladmin.googleapis.com",
    "secretmanager.googleapis.com",
  ]
  depends_on = [module.github_ci] # the Service Usage API
}

module "app_database" {
  source     = "../../modules/app-database"
  region     = "us-east1"
  depends_on = [module.app_services]
}

output "app_database" {
  value = module.app_database.instance
}

# .github/actions/gcp-login/action.yml has these two values for "production"
output "github_actions" {
  value = {
    workload_identity_provider = module.github_ci.workload_identity_provider
    service_account            = module.github_ci.service_account_email
  }
}
