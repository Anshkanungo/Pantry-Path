#!/usr/bin/env bash
# Deploy an app image to an environment: the migrations (a Cloud Run job) first, then a
# new revision of the service, then a smoke test. If the smoke test fails, traffic goes
# back to the previous revision (migrations are not undone: keep them backward compatible).
# CI runs it (.github/workflows/deploy-app.yml); by hand, with the values from
# `terraform output -json app` in infra/envs/<environment>/:
#
#   GCP_PROJECT_ID=... GCP_REGION=us-east1 IMAGE=<region>-docker.pkg.dev/.../app:<tag> \
#   CLOUD_SQL_INSTANCE=<project>:<region>:<instance> \
#   APP_SERVICE_ACCOUNT=... MIGRATE_SERVICE_ACCOUNT=... VPC_NETWORK=... VPC_SUBNETWORK=... \
#   backend/deploy/deploy.sh
#
# Optional: APP_MODE (demo or live, default demo); for live mode MODEL_SERVER_URL,
# APP_USER_AGENT.
#
# Needs: gcloud (authenticated), envsubst, curl.
set -euo pipefail
: "${GCP_PROJECT_ID:?set GCP_PROJECT_ID}" "${GCP_REGION:?set GCP_REGION}" "${IMAGE:?set IMAGE}"
: "${CLOUD_SQL_INSTANCE:?set CLOUD_SQL_INSTANCE (project:region:instance)}"
: "${APP_SERVICE_ACCOUNT:?set APP_SERVICE_ACCOUNT}"
: "${MIGRATE_SERVICE_ACCOUNT:?set MIGRATE_SERVICE_ACCOUNT}"
: "${VPC_NETWORK:?set VPC_NETWORK}" "${VPC_SUBNETWORK:?set VPC_SUBNETWORK}"
export APP_SERVICE="${APP_SERVICE:-pantrypath-app}"
export MIGRATE_JOB="${MIGRATE_JOB:-pantrypath-migrate}"
# Live mode's settings, optional while the app runs in demo mode: the model server's URL
# and the user agent sent to Open Food Facts / Nominatim (deploy-app.yml passes the
# environment's MODEL_SERVER_URL and APP_USER_AGENT variables)
export MODEL_SERVER_URL="${MODEL_SERVER_URL:-}" APP_USER_AGENT="${APP_USER_AGENT:-}"
# demo or live (deploy-app.yml passes the environment's APP_MODE variable)
export APP_MODE="${APP_MODE:-demo}"
[[ "$APP_MODE" == demo || "$APP_MODE" == live ]] || { echo "APP_MODE must be demo or live, not '$APP_MODE'" >&2; exit 1; }
export GCP_REGION IMAGE CLOUD_SQL_INSTANCE APP_SERVICE_ACCOUNT MIGRATE_SERVICE_ACCOUNT
export VPC_NETWORK VPC_SUBNETWORK

here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
P=(--project "$GCP_PROJECT_ID" --region "$GCP_REGION")

# The store API keys live mode reads (infra/modules/airflow-secrets): an env entry for each
# secret that has a value. Cloud Run refuses a revision referencing a secret with none, and
# the values are added by hand, so an unset key is left out with a warning.
STORE_SECRET_ENV=""
for pair in KROGER_CLIENT_ID=kroger-client-id KROGER_CLIENT_SECRET=kroger-client-secret \
            REDCIRCLE_API_KEY=redcircle-api-key; do
  var="${pair%%=*}" secret="${pair#*=}"
  if [[ -n "$(gcloud secrets versions list "$secret" --project "$GCP_PROJECT_ID" \
        --filter state=enabled --limit 1 --format 'value(name)' 2>/dev/null)" ]]; then
    STORE_SECRET_ENV+="            - name: $var
              valueFrom:
                secretKeyRef:
                  name: $secret
                  key: latest
"
  else
    echo "warning: secret $secret has no value; $var is left out (live mode needs it)" >&2
  fi
done
export STORE_SECRET_ENV

# Only these variables are filled in, so nothing else in the specs is touched
render() {
  envsubst '${APP_SERVICE} ${MIGRATE_JOB} ${GCP_REGION} ${IMAGE} ${CLOUD_SQL_INSTANCE} ${APP_SERVICE_ACCOUNT} ${MIGRATE_SERVICE_ACCOUNT} ${MODEL_SERVER_URL} ${APP_USER_AGENT} ${STORE_SECRET_ENV} ${APP_MODE} ${VPC_NETWORK} ${VPC_SUBNETWORK}' \
    < "$here/$1" > "$tmp/$1"
}

echo "== Migrations ($MIGRATE_JOB)"
render migrate-job.yaml
gcloud run jobs replace "$tmp/migrate-job.yaml" "${P[@]}" --quiet
gcloud run jobs execute "$MIGRATE_JOB" "${P[@]}" --wait

echo "== New revision of $APP_SERVICE"
previous="$(gcloud run services describe "$APP_SERVICE" "${P[@]}" \
  --format 'value(status.latestReadyRevisionName)' 2>/dev/null || true)"
render service.yaml
# Waits until the revision is ready (its startup probe passed) or fails; a failed revision
# never gets traffic
gcloud run services replace "$tmp/service.yaml" "${P[@]}" --quiet
# Anyone may open the app; the API has its own logins. An organization policy that
# restricts allUsers (domain-restricted sharing) makes this fail: the app is then private.
gcloud run services add-iam-policy-binding "$APP_SERVICE" "${P[@]}" \
  --member allUsers --role roles/run.invoker --quiet >/dev/null
url="$(gcloud run services describe "$APP_SERVICE" "${P[@]}" --format 'value(status.url)')"

echo "== Smoke test: $url"
smoke() {
  curl -fsS --retry 3 --retry-all-errors --max-time 20 "$url/api/health" | grep -q '"status":"ok"' &&
  curl -fsS --max-time 20 "$url/api/config" | grep -q '"allergens"' &&
  curl -fsS --max-time 20 "$url/" | grep -q '<div id="root">'
}
if ! smoke; then
  echo "Smoke test failed" >&2
  if [[ -n "$previous" ]]; then
    echo "Sending traffic back to $previous" >&2
    gcloud run services update-traffic "$APP_SERVICE" "${P[@]}" --to-revisions "$previous=100"
  fi
  exit 1
fi
echo "Deployed $IMAGE to $url"
