variable "region" {
  type = string
}

variable "instance_name" {
  type    = string
  default = "pantrypath-db"
}

variable "tier" {
  type        = string
  default     = "db-g1-small" # shared core, 1.7 GB, ~50 connections: the app opens up to 20
  description = "Cloud SQL machine type (Enterprise edition)"
}

variable "database" {
  type    = string
  default = "pantrypath"
}

variable "owner_user" {
  type        = string
  default     = "pantrypath_owner"
  description = "The database owner: the migrations connect as it, the app never does"
}
