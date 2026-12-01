# Resources that changed address: Terraform moves them in state instead of replacing them.

# The DVC bucket moved to ../../bootstrap/staging/ (2026-11-30): forget it here without
# deleting it (bootstrap imports it); its access moved to the dvc-access module.
removed {
  from = module.dvc_bucket.google_storage_bucket.dvc
  lifecycle {
    destroy = false
  }
}

moved {
  from = module.dvc_bucket.google_storage_bucket_iam_member.reader
  to   = module.dvc_access.google_storage_bucket_iam_member.reader
}

moved {
  from = module.dvc_bucket.google_storage_bucket_iam_member.prefix_writer
  to   = module.dvc_access.google_storage_bucket_iam_member.prefix_writer
}
