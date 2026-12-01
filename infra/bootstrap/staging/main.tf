# CI's way into staging: GitHub's login and its account, plus the state bucket of
# ../../envs/staging/. Applied by hand, rarely; nothing in CI changes it, and destroying
# the environment leaves it alone (../../modules/github-ci/main.tf).

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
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

# .github/actions/gcp-login/action.yml has these two values for "staging"
output "github_actions" {
  value = {
    workload_identity_provider = module.github_ci.workload_identity_provider
    service_account            = module.github_ci.service_account_email
  }
}
