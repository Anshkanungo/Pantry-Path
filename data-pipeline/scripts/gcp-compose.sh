#!/usr/bin/env bash
# Runs docker compose on the Airflow VM (infra/modules/airflow-vm) with the GCP override,
# Airflow's secrets from Secret Manager and the VM's environment (production/staging). Use it for every compose command on the VM:
#
#   scripts/gcp-compose.sh up -d --build
#   scripts/gcp-compose.sh ps
#   scripts/gcp-compose.sh logs -f airflow-scheduler
#
# The secrets (infra/modules/airflow-secrets) are read with the VM's service account and passed to
# compose as environment variables only: nothing is written to disk. Containers keep the
# values they were created with, so Docker's restarts after a reboot don't need this.
set -euo pipefail
cd "$(dirname "$0")/.."   # data-pipeline/

secret() {
  local value
  value="$(gcloud secrets versions access latest --secret "$1" --quiet)"
  # Never fall back to compose's local defaults on the VM
  [[ -n "$value" ]] || { echo "error: secret $1 is empty" >&2; exit 1; }
  printf '%s' "$value"
}

AIRFLOW_DB_PASSWORD="$(secret airflow-db-password)"
_AIRFLOW_WWW_USER_PASSWORD="$(secret airflow-admin-password)"
FERNET_KEY="$(secret airflow-fernet-key)"
AIRFLOW__API_AUTH__JWT_SECRET="$(secret airflow-jwt-secret)"
export AIRFLOW_DB_PASSWORD _AIRFLOW_WWW_USER_PASSWORD FERNET_KEY AIRFLOW__API_AUTH__JWT_SECRET

# Store API keys for requests (added by hand, see infra/modules/airflow-secrets). Optional:
# without a value only requests fail, so warn and carry on with it empty.
optional_secret() {
  gcloud secrets versions access latest --secret "$1" --quiet 2>/dev/null \
    || echo "warning: secret $1 has no value; requests needing it will fail" >&2
}

KROGER_CLIENT_ID="$(optional_secret kroger-client-id)"
KROGER_CLIENT_SECRET="$(optional_secret kroger-client-secret)"
REDCIRCLE_API_KEY="$(optional_secret redcircle-api-key)"
export KROGER_CLIENT_ID KROGER_CLIENT_SECRET REDCIRCLE_API_KEY

# The VM's environment (production or staging), set by Terraform as instance metadata.
# dvc-version pushes to the DVC remote of the same name (.dvc/config).
PANTRYPATH_DVC_REMOTE="$(curl -fsS -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/attributes/pantrypath-env)" \
  || { echo "error: instance metadata pantrypath-env is not set" >&2; exit 1; }
export PANTRYPATH_DVC_REMOTE

exec docker compose -f docker-compose.yaml -f docker-compose.gcp.yaml "$@"
