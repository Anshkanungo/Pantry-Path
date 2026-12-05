#!/usr/bin/env bash
# Deploy an app image to an environment: the migrations (a Cloud Run job) first, then a
# new revision of the service with all traffic, then a smoke test. If the smoke test
# fails, traffic goes back to the previous revision (migrations are not undone: keep them
# backward compatible).
#
# The service, the job and their settings (scaling, secrets, mode, model server, network)
# are Terraform's: infra/modules/app-runtime. This only changes the image, which Terraform
# leaves alone, and starts the app (one instance) if infra-teardown.yml's stop scaled it to
# zero. Apply infra/envs/<environment>/ first; the values come from `terraform output app`.
# CI runs it (.github/workflows/deploy-app.yml); by hand:
#
#   GCP_PROJECT_ID=... GCP_REGION=us-east1 IMAGE=<region>-docker.pkg.dev/.../app:<tag> \
#     backend/deploy/deploy.sh
#
# Needs: gcloud (authenticated), curl.
set -euo pipefail
: "${GCP_PROJECT_ID:?set GCP_PROJECT_ID}" "${GCP_REGION:?set GCP_REGION}" "${IMAGE:?set IMAGE}"
APP_SERVICE="${APP_SERVICE:-pantrypath-app}"
MIGRATE_JOB="${MIGRATE_JOB:-pantrypath-migrate}"
P=(--project "$GCP_PROJECT_ID" --region "$GCP_REGION")

# `gcloud run deploy` would create a missing service with default settings
for kind in services jobs; do
  name=$([[ $kind == services ]] && echo "$APP_SERVICE" || echo "$MIGRATE_JOB")
  if ! gcloud run "$kind" describe "$name" "${P[@]}" >/dev/null 2>&1; then
    echo "No Cloud Run ${kind%s} $name: apply infra/envs/<environment>/ first" >&2
    exit 1
  fi
done

echo "== Migrations ($MIGRATE_JOB)"
gcloud run jobs update "$MIGRATE_JOB" "${P[@]}" --image "$IMAGE" --quiet
gcloud run jobs execute "$MIGRATE_JOB" "${P[@]}" --wait

echo "== New revision of $APP_SERVICE"
previous="$(gcloud run services describe "$APP_SERVICE" "${P[@]}" \
  --format 'value(status.latestReadyRevisionName)')"
# Waits until the revision is ready (its startup probe passed) or fails; a failed revision
# never gets traffic. One instance, always on (also after a stop scaled it to zero).
gcloud run deploy "$APP_SERVICE" "${P[@]}" --image "$IMAGE" --min-instances 1 --quiet
# After a rollback, traffic is pinned to the earlier revision: the new one takes it all
gcloud run services update-traffic "$APP_SERVICE" "${P[@]}" --to-latest --quiet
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
