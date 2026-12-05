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
  description = "What backend/deploy/deploy.sh needs (deploy-app.yml reads it)"
  value = merge(module.app_runtime.deploy, {
    # Direct VPC egress: the app's outgoing traffic leaves from module.network's static IP
    vpc_network    = module.network.network_name
    vpc_subnetwork = module.network.subnetwork_name
    egress_ip      = module.network.egress_ip
  })
}

output "model" {
  description = "What the model pipeline's release needs (model-pipeline.yml reads it)"
  value       = module.model_runtime.deploy
}
