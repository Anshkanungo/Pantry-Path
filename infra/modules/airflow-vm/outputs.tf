# Known even while the VM is suspended (enabled = false)
output "instance_name" {
  value = local.instance_name
}

output "zone" {
  value = var.zone
}

output "running" {
  value = var.enabled
}

output "data_disk" {
  value = google_compute_disk.airflow_data.name
}

output "service_account_email" {
  value = google_service_account.airflow_vm.email
}

output "service_account_name" {
  value       = google_service_account.airflow_vm.name
  description = "Full resource name, for IAM bindings on the account itself"
}

output "service_account_member" {
  value = google_service_account.airflow_vm.member
}
