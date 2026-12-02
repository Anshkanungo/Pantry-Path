# What outlives ../../envs/staging/: CI's way in (GitHub's login and its account),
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
    prefix = "bootstrap/staging"
  }
}

provider "google" {
  project = "pantrypath-staging-27e5"
}

module "github_ci" {
  source             = "../../modules/github-ci"
  project_id         = "pantrypath-staging-27e5"
  github_repository  = "Khushal070/Pantry-Path"
  github_environment = "staging"
  github_ref         = null # any branch: test a PR before merging
  state_bucket       = "pantrypath-staging-27e5-tfstate"
}

# The pipeline's DVC remote: the "staging" remote in .dvc/config. Its VM's access to it
# is in ../../envs/staging/ (modules/dvc-access).
module "dvc_bucket" {
  source       = "../../modules/dvc-bucket"
  name         = "pantrypath-staging-27e5-dvc"
  location     = "us-east1"
  environments = ["staging"]
  depends_on   = [module.github_ci] # the Storage API
}

# The bucket was made by ../../envs/staging/ at first (2026-11-30); this takes it over
# (that root's moved.tf lets go of it). A no-op once it's in this state.
import {
  to = module.dvc_bucket.google_storage_bucket.dvc
  id = "pantrypath-staging-27e5-dvc"
}

output "dvc_remotes" {
  value = module.dvc_bucket.remotes
}

# The app's database (Cloud SQL) and its secrets: accounts, encrypted preferences and
# saved lists outlive a destroy of ../../envs/staging/, which holds the app's access to them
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

# .github/actions/gcp-login/action.yml has these two values for "staging"
output "github_actions" {
  value = {
    workload_identity_provider = module.github_ci.workload_identity_provider
    service_account            = module.github_ci.service_account_email
  }
}
