variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "invokers" {
  type        = map(string)
  default     = {}
  description = "Members that may call the model server (e.g. the app's account), by role"
}
