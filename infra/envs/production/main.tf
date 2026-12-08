# Production: everything Pantry Path runs on in GCP. Each module is one concern
# (../../modules/); this file wires them together.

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
  environment   = "production"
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

# The pipeline's DVC remote: the "production" remote in .dvc/config. The bucket itself is
# in ../../bootstrap/production/, so a destroy leaves it; this is the VM's access to it.
# Staging has its own bucket in its own project.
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
    airflow_vm_production = { member = module.airflow_vm.service_account_member, prefix = "production" }
  }
}

# The app: one Cloud Run service (backend API + React app) and its migrations job. The
# database and its secrets are in ../../bootstrap/production/, so a destroy leaves them; this is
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
  # Live mode calls the model server below
  model_server_url = var.app_mode == "live" ? module.model_runtime.deploy.url : ""
  # Live mode's store API keys, the same secrets the Airflow VM reads
  store_secret_ids = {
    for role in ["kroger_client_id", "kroger_client_secret", "redcircle_api_key"] :
    role => module.airflow_secrets.secret_ids[role]
  }
  # Hosted LLM (docs/deployment.md, "A hosted LLM"): variables.tf turns it on
  llm_api_key_secret = var.app_llm_api_key_secret
  llm_provider       = var.app_llm_provider
  llm_model          = var.app_llm_model
  a1_model           = var.app_a1_model
  a2_model           = var.app_a2_model
  a3_model           = var.app_a3_model
  depends_on         = [module.project_services]
}

# The model server: Ollama serving the champion model on Cloud Run (ml/serving/): the
# service and its settings, its image and champion repositories, its account and its
# callers. model-pipeline.yml's release deploys each new image.
module "model_runtime" {
  source        = "../../modules/model-runtime"
  project_id    = var.project_id
  region        = var.region
  min_instances = var.model_min_instances
  invokers = {
    app = "serviceAccount:${module.app_runtime.deploy.app_service_account}" # live mode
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
