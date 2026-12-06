# Infrastructure (Terraform)

GCP infrastructure for Pantry Path, in the usual modules + environments layout:

```
infra/
├── modules/                  one concern each, no provider config, no state
│   ├── project-services/     the project's APIs
│   ├── network/              custom VPC and subnet, Cloud NAT with the app's static egress IP
│   ├── airflow-secrets/      Airflow's 4 generated secrets and the store API keys
│   ├── airflow-vm/           Airflow VM, its service account, persistent data disk,
│   │   └── scripts/          daily snapshots, IAP firewall rule, startup script
│   ├── dvc-bucket/           DVC remote bucket, one prefix per environment
│   ├── dvc-access/           who may read and write it
│   ├── app-database/         the app's Cloud SQL Postgres and its secrets
│   ├── app-runtime/          the app's Cloud Run service and migrations job, its
│   │                         image repository and service accounts
│   ├── model-runtime/        the model server: its Cloud Run service, image and
│   │                         champion repositories, service account and callers
│   ├── github-ci/            CI's login (workload identity federation) and account,
│   │                         and an environment's state bucket
│   └── github-dvc-reader/    a read-only CI login for the DVC bucket, any branch
├── bootstrap/
│   ├── production/           a Terraform root per environment, applied by hand:
│   └── staging/              CI's login, the DVC bucket and the app's database,
│                             which outlive a destroy
├── envs/
│   ├── production/           a Terraform root: backend, providers, variables, and
│   │                         the modules wired together (main.tf). CI applies it.
│   └── staging/              the same, in its own project, for testing branches
```

## Environments

Each environment is its own GCP project, so a mistake in staging can't touch production:

| | production | staging |
|---|---|---|
| GCP project | `arched-catwalk-516022-d2` | `pantrypath-staging-27e5` |
| DVC remote (`.dvc/config`) | `production` | `staging` (own bucket) |
| Deploys from | `main` only | any branch, e.g. a PR's |

The VM knows its environment from the `pantrypath-env` instance metadata, which
`data-pipeline/scripts/gcp-compose.sh` turns into the DVC remote it pushes to.

## Logs

Everything is in the environment project's Logs Explorer:

| Source | Query |
|---|---|
| The app (backend + React app) | `resource.type="cloud_run_revision"` `resource.labels.service_name="pantrypath-app"` |
| The migrations job | `resource.type="cloud_run_job"` `resource.labels.job_name="pantrypath-migrate"` |
| The model server | `resource.type="cloud_run_revision"` `resource.labels.service_name="pantrypath-model-server"` |
| The Airflow VM's containers | `logName:"gcplogs-docker-driver"` `jsonPayload.container.metadata."com.docker.compose.service"="airflow-scheduler"` |

The VM's containers write to Cloud Logging through Docker's `gcplogs` driver
(`data-pipeline/docker-compose.gcp.yaml`); `gcp-compose.sh logs` still works on the VM.
Airflow's per-task log files stay on the VM (`data-pipeline/logs/airflow`), also shown in
the Airflow UI.

## Deploying, stopping, destroying

All by hand, from GitHub Actions (Run workflow) or `gh`:

```bash
# terraform apply, then deploy: brings a stopped or destroyed environment back
gh workflow run deploy-data-pipeline.yml --ref my-branch -f environment=staging
gh workflow run deploy-data-pipeline.yml --ref main -f environment=production

# The app (backend + React app on Cloud Run, backend/README.md "Deploying"). It applies
# envs/<environment>/ too, but leaves the Airflow VM running or stopped, as it was.
gh workflow run deploy-app.yml --ref my-branch -f environment=staging

# The model server (production only, ml/README.md "Deployment"): applies envs/production/
# the same way, then deploys the committed champion
gh workflow run model-pipeline.yml --ref main -f release=true

# Save costs (confirm = the environment's name)
gh workflow run infra-teardown.yml -f environment=staging -f action=stop -f confirm=staging
gh workflow run infra-teardown.yml -f environment=staging -f action=destroy -f confirm=staging
```

- **stop** stops the Airflow VM, nearly all the pipeline's cost: only its disks are
  billed (about $6 a month). It also scales the app to zero and stops its Cloud SQL
  database (only its storage is billed), and in production scales the model server to
  zero (`model_min_instances=0`; otherwise it keeps one instance warm). The next deploys
  start them and pick up where they left off. Locally: `terraform apply -var stopped=true`
  (the VM only).
- **destroy** is `terraform destroy` of `envs/<environment>/`: everything there, including
  the app's and the model server's Cloud Run services, the migrations job and Airflow's
  database (the disk's daily snapshots outlive it, 7 days). The DVC bucket and its data
  versions stay: they're in `bootstrap/<environment>/`. The next deploy starts Airflow
  from scratch. The app's database is stopped, never deleted: it's in `bootstrap/`.

The Cloud Run services and the job are Terraform's, settings included, but a deploy sets
their image (and a rollback their traffic), and whether the app runs is stop's and the
next deploy's: Terraform leaves those alone (`ignore_changes`). A change to the app's
settings applies with the next `terraform apply` from any workflow and rolls a new
revision, which ends open chats.

A deploy of a staging branch also applies that branch's Terraform to staging, so infra
changes can be tested before merging too.

## CI's login (bootstrap)

`bootstrap/<environment>/` holds what must outlive `envs/<environment>/`: the workload
identity pool that GitHub logs in through, `pp-github-ci` (owner of its project), the
DVC bucket, and the app's Cloud SQL instance (`pantrypath-db`) with its Secret Manager
secrets (database URLs and passwords, the profile encryption key). It's apart from `envs/`
so a destroy never locks CI out or deletes data versions or users' data; `envs/` only
grants the VM access to the bucket and the app's accounts access to the database and
their secrets. The instance has deletion protection in Terraform and in Cloud SQL. GCP only accepts this
repository's jobs in the GitHub environment of the same name, and production only from
`main`. `.github/actions/gcp-login` has each environment's login values
(`terraform output github_actions`).

Production's bootstrap also has a second, read-only login (`modules/github-dvc-reader`):
`pp-github-dvc-read` can only read the DVC bucket, and GCP accepts it from any branch of
this repository, pull requests included (not from forks: they get no token). The model
pipeline's `evaluate` job pulls the dish catalog with it (`terraform output
github_dvc_reader`). It has its own identity pool: github-ci's account is bound to every
token in its pool from this repository, so a looser provider in that pool would let any
branch act as `pp-github-ci`.

It changes rarely, and only by hand: `cd infra/bootstrap/<environment> && terraform apply`.
Setting up a new environment: create the project, apply its bootstrap, then deploy.
After the first bootstrap apply, back up the app's profile key outside the project
(`backend/README.md`, "Deploying"): without it, saved profiles can't be decrypted.

## State

All in versioned buckets, never deleted by a destroy:

| Root | Bucket | Prefix |
|---|---|---|
| `envs/production` | `arched-catwalk-516022-d2-tfstate` (made by hand) | `infra` (predates `envs/`) |
| `envs/staging` | `pantrypath-staging-27e5-tfstate` (made by `bootstrap/staging`) | `envs/staging` |
| `bootstrap/*` | `arched-catwalk-516022-d2-tfstate` | `bootstrap/<environment>` |

`envs/*/moved.tf` maps resources' old addresses to their new ones, so Terraform moves them
in state instead of replacing them.

## Running Terraform locally

Terraform uses Application Default Credentials (`gcloud auth application-default login`).
`terraform plan` prints the identity in use (`terraform_identity`). Each environment's
`project_id` is a default in its `variables.tf`, so there's nothing to fill in:

```bash
cd infra/envs/staging                               # or production, or bootstrap/<env>
terraform init
terraform plan
terraform apply
```

Useful outputs: `terraform output airflow_vm` (SSH command), `dvc_remote` and `app`
(what `backend/deploy/deploy.sh` needs); in `bootstrap/<env>`, `app_database`.
