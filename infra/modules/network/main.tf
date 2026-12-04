# Custom-mode VPC: subnets only where we create them, and no firewall rules except the
# ones callers add (the "default" network opens SSH and RDP to the internet).
#
# With no rules, GCP blocks all ingress and allows all egress.

resource "google_compute_network" "main" {
  name                    = "${var.name}-vpc"
  auto_create_subnetworks = false # custom mode
  routing_mode            = "REGIONAL"
}

resource "google_compute_subnetwork" "main" {
  name          = "${var.name}-${var.region}"
  network       = google_compute_network.main.id
  region        = var.region
  ip_cidr_range = var.subnet_cidr

  # VMs can reach Google APIs (Storage, Secret Manager, ...) over Google's network,
  # and still could if they lost their external IP
  private_ip_google_access = true
}

# ---- Outgoing traffic from one fixed address ----
#
# The app (Cloud Run) sends all its outgoing traffic into this subnet (Direct VPC egress,
# backend/deploy/service.yaml), and Cloud NAT sends it on from a reserved static IP. Kroger's
# API refuses Cloud Run's shared outgoing addresses (HTTP 403 "Access Denied" from its CDN)
# but answers a dedicated one, and a fixed address is one Kroger could allowlist. NAT only
# serves what has no external IP of its own, so the Airflow VM keeps its own address.

resource "google_compute_address" "egress" {
  name         = "${var.name}-egress"
  region       = var.region
  address_type = "EXTERNAL"
  description  = "The app's outgoing address (Cloud NAT)"
}

resource "google_compute_router" "main" {
  name    = "${var.name}-router"
  region  = var.region
  network = google_compute_network.main.id
}

resource "google_compute_router_nat" "main" {
  name                               = "${var.name}-nat"
  router                             = google_compute_router.main.name
  region                             = var.region
  nat_ip_allocate_option             = "MANUAL_ONLY"
  nat_ips                            = [google_compute_address.egress.self_link]
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"
  subnetwork {
    name                    = google_compute_subnetwork.main.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
  log_config {
    enable = true
    filter = "ERRORS_ONLY" # e.g. ports running out
  }
}
