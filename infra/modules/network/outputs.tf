output "network_name" {
  value = google_compute_network.main.name
}

output "network_id" {
  value = google_compute_network.main.id
}

output "subnetwork_id" {
  value = google_compute_subnetwork.main.id
}

output "subnetwork_name" {
  value = google_compute_subnetwork.main.name
}

output "egress_ip" {
  description = "The fixed address the app's outgoing traffic comes from (Cloud NAT)"
  value       = google_compute_address.egress.address
}
