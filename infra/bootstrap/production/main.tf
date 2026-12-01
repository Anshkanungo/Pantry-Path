# CI's way into production: GitHub's login and its account, plus the state bucket of
# ../../envs/production/. Applied by hand, rarely; nothing in CI changes it, and destroying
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

# .github/actions/gcp-login/action.yml has these two values for "production"
output "github_actions" {
  value = {
    workload_identity_provider = module.github_ci.workload_identity_provider
    service_account            = module.github_ci.service_account_email
  }
}
