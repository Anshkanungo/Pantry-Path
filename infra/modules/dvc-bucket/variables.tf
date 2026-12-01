variable "name" {
  type        = string
  description = "Bucket name (global)"
}

variable "location" {
  type = string
}

variable "environments" {
  type        = list(string)
  description = "One prefix per environment: gs://<name>/<env>/dvcstore"
}
