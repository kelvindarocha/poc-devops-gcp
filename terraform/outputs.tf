output "image" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}/web"
}

output "workload_identity_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}