output "workload_identity_provider" {
  value       = google_iam_workload_identity_pool_provider.github.name
  description = "workload_identity_provider for google-github-actions/auth"
}

output "service_account_email" {
  value       = google_service_account.github_ci.email
  description = "service_account for google-github-actions/auth"
}
