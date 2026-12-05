# Staging: a copy of production (../production/) in its own GCP project, for testing a
# branch or PR before it reaches main. Same modules; differences are marked "staging".

# Who Terraform runs as and which project it targets: `terraform plan` prints these, a
# quick check that the right credentials are in use before anything changes.
data "google_project" "this" {}

data "google_client_openid_userinfo" "me" {}

module "project_services" {
  source = "../../modules/project-services"
  services = [
    "cloudresourcemanager.googleapis.com", # Terraform reads and edits project IAM
    "serviceusage.googleapis.com",         # enabling APIs
    "iam.googleapis.com",                  # service accounts
    "iamcredentials.googleapis.com",       # GitHub Actions: workload identity federation
    "sts.googleapis.com",                  #   (token exchange)
    "artifactregistry.googleapis.com",     # container images
    "run.googleapis.com",                  # backend, frontend, model server
    "secretmanager.googleapis.com",        # API keys, the Airflow secrets
    "compute.googleapis.com",              # the Airflow VM
    "iap.googleapis.com",                  # SSH / Airflow UI tunnel to the VM
    "oslogin.googleapis.com",              # SSH keys for OS Login (people and the deploy)
    "storage.googleapis.com",              # DVC store, pipeline data
    "sqladmin.googleapis.com",             # the app's database (in ../../bootstrap/)
    "logging.googleapis.com",
    "monitoring.googleapis.com",
  ]
}

module "network" {
  source      = "../../modules/network"
  name        = "pantrypath"
  region      = var.region
  subnet_cidr = var.subnet_cidr
  depends_on  = [module.project_services]
}

module "airflow_secrets" {
  source     = "../../modules/airflow-secrets"
  depends_on = [module.project_services]
}

module "airflow_vm" {
  source        = "../../modules/airflow-vm"
  project_id    = var.project_id
  environment   = "staging"
  region        = var.region
  zone          = var.zone
  running       = !var.stopped
  machine_type  = var.airflow_vm_machine_type
  data_disk_gb  = var.airflow_data_disk_gb
  network_name  = module.network.network_name
  subnetwork_id = module.network.subnetwork_id
  secret_ids    = module.airflow_secrets.secret_ids
  depends_on    = [module.project_services]
}

# The pipeline's DVC remote: the "staging" remote in .dvc/config. The bucket itself is
# in ../../bootstrap/staging/, so a destroy leaves it; this is the VM's access to it.
# No access to production's bucket.
locals {
  dvc_bucket = "${var.project_id}-dvc"
}

module "dvc_access" {
  source = "../../modules/dvc-access"
  bucket = local.dvc_bucket
  readers = {
    airflow_vm = module.airflow_vm.service_account_member
  }
  prefix_writers = {
    airflow_vm_staging = { member = module.airflow_vm.service_account_member, prefix = "staging" }
  }
}

# The app: one Cloud Run service (backend API + React app) and its migrations job. The
# database and its secrets are in ../../bootstrap/staging/, so a destroy leaves them; this is
# the service, the job, the image repository and the accounts that read the secrets.
# deploy-app.yml deploys each new image.
module "app_runtime" {
  source          = "../../modules/app-runtime"
  project_id      = var.project_id
  region          = var.region
  network_name    = module.network.network_name
  subnetwork_name = module.network.subnetwork_name
  mode            = var.app_mode
  user_agent      = var.app_user_agent
  # Live mode's store API keys, the same secrets the Airflow VM reads
  store_secret_ids = {
    for role in ["kroger_client_id", "kroger_client_secret", "redcircle_api_key"] :
    role => module.airflow_secrets.secret_ids[role]
  }
  depends_on = [module.project_services]
}

# The app's service and migrations job were made by backend/deploy/deploy.sh at first;
# these take them over (2026-12-05). No-ops once they're in this state.
import {
  to = module.app_runtime.google_cloud_run_v2_service.app
  id = "projects/${var.project_id}/locations/${var.region}/services/pantrypath-app"
}

import {
  to = module.app_runtime.google_cloud_run_v2_job.migrate
  id = "projects/${var.project_id}/locations/${var.region}/jobs/pantrypath-migrate"
}
