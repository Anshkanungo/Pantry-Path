#!/usr/bin/env bash
# Deploy an app image to an environment: the migrations (a Cloud Run job) first, then a
# new revision of the service, then a smoke test. If the smoke test fails, traffic goes
# back to the previous revision (migrations are not undone: keep them backward compatible).
# CI runs it (.github/workflows/deploy-app.yml); by hand, with the values from
# `terraform output -json app` in infra/envs/<environment>/:
#
#   GCP_PROJECT_ID=... GCP_REGION=us-east1 IMAGE=<region>-docker.pkg.dev/.../app:<tag> \
#   CLOUD_SQL_INSTANCE=<project>:<region>:<instance> \
#   APP_SERVICE_ACCOUNT=... MIGRATE_SERVICE_ACCOUNT=... backend/deploy/deploy.sh
#
# Needs: gcloud (authenticated), envsubst, curl.
set -euo pipefail
: "${GCP_PROJECT_ID:?set GCP_PROJECT_ID}" "${GCP_REGION:?set GCP_REGION}" "${IMAGE:?set IMAGE}"
: "${CLOUD_SQL_INSTANCE:?set CLOUD_SQL_INSTANCE (project:region:instance)}"
: "${APP_SERVICE_ACCOUNT:?set APP_SERVICE_ACCOUNT}"
: "${MIGRATE_SERVICE_ACCOUNT:?set MIGRATE_SERVICE_ACCOUNT}"
export APP_SERVICE="${APP_SERVICE:-pantrypath-app}"
export MIGRATE_JOB="${MIGRATE_JOB:-pantrypath-migrate}"
export GCP_REGION IMAGE CLOUD_SQL_INSTANCE APP_SERVICE_ACCOUNT MIGRATE_SERVICE_ACCOUNT

here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
P=(--project "$GCP_PROJECT_ID" --region "$GCP_REGION")

# Only these variables are filled in, so nothing else in the specs is touched
render() {
  envsubst '${APP_SERVICE} ${MIGRATE_JOB} ${GCP_REGION} ${IMAGE} ${CLOUD_SQL_INSTANCE} ${APP_SERVICE_ACCOUNT} ${MIGRATE_SERVICE_ACCOUNT}' \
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
