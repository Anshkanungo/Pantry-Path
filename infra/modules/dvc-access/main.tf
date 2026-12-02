# Who may use an environment's DVC bucket (../dvc-bucket/, made by infra/bootstrap/).
# Lives with the environment (infra/envs/), since the members are its accounts: a
# destroy removes this access and leaves the bucket.

# Readers see the whole bucket (DVC lists the remote to see what's already pushed)
resource "google_storage_bucket_iam_member" "reader" {
  for_each = var.readers
  bucket   = var.bucket
  role     = "roles/storage.objectViewer"
  member   = each.value
}

# Writers create objects under one prefix only
resource "google_storage_bucket_iam_member" "prefix_writer" {
  for_each = var.prefix_writers
  bucket   = var.bucket
  role     = "roles/storage.objectCreator"
  member   = each.value.member
  condition {
    title       = "${each.value.prefix}-prefix-only"
    description = "Create objects under ${each.value.prefix}/ only"
    expression  = "resource.name.startsWith(\"projects/_/buckets/${var.bucket}/objects/${each.value.prefix}/\")"
  }
}
