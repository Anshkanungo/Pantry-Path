variable "project_id" {
  type = string
}

variable "environment" {
  type        = string
  description = "production or staging: the VM's DVC remote (a remote of that name in .dvc/config)"
}

variable "region" {
  type        = string
  description = "Region of the snapshot schedule (the zone's region)"
}

variable "zone" {
  type = string
}

variable "enabled" {
  type        = bool
  default     = true
  description = "false removes the VM but keeps its data disk (suspend to save costs)"
}

variable "machine_type" {
  type        = string
  description = "e.g. e2-standard-2 (2 vCPU, 8 GB: the pipeline is tested with 8 GB for Docker)"
}

variable "data_disk_gb" {
  type        = number
  description = "Size of the persistent data disk (can grow later, not shrink)"
}

variable "network_name" {
  type        = string
  description = "VPC for the IAP firewall rule"
}

variable "subnetwork_id" {
  type = string
}

variable "secret_ids" {
  type        = map(string)
  description = "Secret Manager secrets the VM may read, by role (fixed keys)"
}
