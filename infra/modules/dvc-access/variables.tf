variable "bucket" {
  type        = string
  description = "Name of the DVC bucket (made by infra/bootstrap/<environment>/)"
}

variable "readers" {
  type        = map(string)
  default     = {}
  description = "IAM members that read the whole bucket, by a fixed key"
}

variable "prefix_writers" {
  type = map(object({
    member = string
    prefix = string
  }))
  default     = {}
  description = "IAM members that create objects under one prefix, by a fixed key"
}
