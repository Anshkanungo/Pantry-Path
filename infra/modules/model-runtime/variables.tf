variable "project_id" {
  type = string
}

variable "region" {
  type        = string
  description = "Region of the image and champion repositories"
}

variable "service_region" {
  type        = string
  description = "Region of the Cloud Run service: one with NVIDIA L4 GPUs on Cloud Run"
}

variable "invokers" {
  type        = map(string)
  default     = {}
  description = "Members that may call the model server (e.g. the app's account), by role"
}
