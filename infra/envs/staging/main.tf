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
  enabled       = !var.suspended
  machine_type  = var.airflow_vm_machine_type
  data_disk_gb  = var.airflow_data_disk_gb
  network_name  = module.network.network_name
  subnetwork_id = module.network.subnetwork_id
  secret_ids    = module.airflow_secrets.secret_ids
  depends_on    = [module.project_services]
}

# The pipeline's DVC remote: the "staging" remote in .dvc/config. No access to
# production's bucket.
module "dvc_bucket" {
  source       = "../../modules/dvc-bucket"
  name         = "${var.project_id}-dvc"
  location     = var.region
  environments = ["staging"]
  readers = {
    airflow_vm = module.airflow_vm.service_account_member
  }
  prefix_writers = {
    airflow_vm_staging = { member = module.airflow_vm.service_account_member, prefix = "staging" }
  }
  depends_on = [module.project_services]
}
