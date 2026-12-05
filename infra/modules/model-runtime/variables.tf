variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "min_instances" {
  type        = number
  default     = 0
  description = "Instances kept warm (0 scales to zero when idle, with a cold start on the next request)"
}

variable "invokers" {
  type        = map(string)
  default     = {}
  description = "Members that may call the model server (e.g. the app's account), by role"
}
