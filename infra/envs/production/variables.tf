variable "project_id" {
  type        = string
  default     = "arched-catwalk-516022-d2"
  description = "GCP project of the production environment"
}

variable "stopped" {
  type        = bool
  default     = false
  description = "true stops the Airflow VM (nearly all the cost); its disks and data stay"
}

variable "region" {
  type    = string
  default = "us-east1"
}

variable "model_service_region" {
  type        = string
  default     = "us-east4" # Northern Virginia: the L4 region nearest var.region
  description = "Region of the model server's Cloud Run service, which needs NVIDIA L4 GPUs (not offered in us-east1)"
}

variable "zone" {
  type    = string
  default = "us-east1-b"
}

variable "subnet_cidr" {
  type        = string
  default     = "10.10.0.0/24" # 252 usable addresses in var.region
  description = "IP range of the main subnet"
}

variable "airflow_vm_machine_type" {
  type        = string
  default     = "e2-standard-2" # 2 vCPU, 8 GB: the pipeline is tested with 8 GB for Docker
  description = "Machine type for the Airflow VM"
}

variable "airflow_data_disk_gb" {
  type        = number
  default     = 10
  description = "Size of the Airflow VM's persistent data disk (can grow later, not shrink)"
}

variable "app_mode" {
  type        = string
  default     = "live"
  description = "The app's mode, demo or live. Production: live: real stores and the model server (module.model_runtime)"
}

variable "app_user_agent" {
  type        = string
  default     = ""
  description = "User agent the app sends to Open Food Facts and Nominatim; empty for the default"
}
