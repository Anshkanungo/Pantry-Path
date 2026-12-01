output "project" {
  value = {
    id     = data.google_project.this.project_id
    number = data.google_project.this.number
  }
}

output "terraform_identity" {
  value = data.google_client_openid_userinfo.me.email
}

output "airflow_vm" {
  value = {
    running         = module.airflow_vm.running
    name            = module.airflow_vm.instance_name
    zone            = module.airflow_vm.zone
    service_account = module.airflow_vm.service_account_email
    data_disk       = module.airflow_vm.data_disk
    ssh             = "gcloud compute ssh ${module.airflow_vm.instance_name} --zone ${module.airflow_vm.zone} --tunnel-through-iap"
  }
}

output "dvc_remote" {
  value = "gs://${local.dvc_bucket}/production/dvcstore"
}

output "app" {
  value = module.app_runtime.deploy
}
