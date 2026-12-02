# DVC remote: one bucket, one prefix per environment (<prefix>/dvcstore). Created by
# infra/bootstrap/<environment>/, so `terraform destroy` of an environment (infra/envs/)
# leaves it and its data versions alone. Who may read and write it is ../dvc-access/.
#
# GCS has no real folders: a prefix is just the start of object names. Writes can be
# limited to one prefix with an IAM condition, but listing is bucket-wide, so every
# reader sees every prefix. Use separate buckets if environments need full isolation.

resource "google_storage_bucket" "dvc" {
  name                        = var.name
  location                    = var.location
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  # No object versioning: DVC stores each file under its content hash and never
  # overwrites one. GCS soft delete (7 days by default) still covers accidental deletes.

  lifecycle {
    prevent_destroy = true # Terraform refuses to delete it: it holds every data version
  }
}
