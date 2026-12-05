#!/usr/bin/env bash
# Deploy a model-server image as a new revision of the Cloud Run service, and send all
# traffic to it. The previous revision stays available for rollback.sh.
#
# The service and its settings (CPU, memory, scaling, timeout, account, callers) are
# Terraform's: infra/modules/model-runtime. This only changes the image, which Terraform
# leaves alone; apply infra/envs/production/ first if the service doesn't exist yet. The
# values come from `terraform output model` there.
#   GCP_PROJECT_ID=... CLOUD_RUN_REGION=us-east4 CLOUD_RUN_SERVICE=pantrypath-model-server \
#   IMAGE=<region>-docker.pkg.dev/<project>/<repo>/pantrypath-model-server:<tag> \
#     ml/serving/deploy.sh
# CLOUD_RUN_REGION is the service's region (output service_region); without it, GCP_REGION.
# Needs: gcloud (authenticated). Prints the service's URL last.
set -euo pipefail
: "${GCP_PROJECT_ID:?set GCP_PROJECT_ID}"
: "${CLOUD_RUN_REGION:=${GCP_REGION:?set CLOUD_RUN_REGION (or GCP_REGION)}}"
: "${CLOUD_RUN_SERVICE:?set CLOUD_RUN_SERVICE}"
: "${IMAGE:?set IMAGE (from python -m pantrypath_ml.registry push-image)}"
P=(--project "$GCP_PROJECT_ID" --region "$CLOUD_RUN_REGION")

# `gcloud run deploy` would create a missing service with default settings
if ! gcloud run services describe "$CLOUD_RUN_SERVICE" "${P[@]}" >/dev/null 2>&1; then
  echo "No Cloud Run service $CLOUD_RUN_SERVICE: apply infra/envs/production/ first" >&2
  exit 1
fi

gcloud run deploy "$CLOUD_RUN_SERVICE" "${P[@]}" --image "$IMAGE" --quiet
# After a rollback, traffic is pinned to the earlier revision: the new one takes it all
gcloud run services update-traffic "$CLOUD_RUN_SERVICE" "${P[@]}" --to-latest --quiet
gcloud run services describe "$CLOUD_RUN_SERVICE" "${P[@]}" --format 'value(status.url)'
