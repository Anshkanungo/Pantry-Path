# Infrastructure (Terraform)

GCP infrastructure for Pantry Path, in the usual modules + environments layout:

```
infra/
├── modules/                  one concern each, no provider config, no state
│   ├── project-services/     the project's APIs
│   ├── network/              custom VPC and subnet
│   ├── airflow-secrets/      Airflow's 4 generated secrets (Secret Manager)
│   ├── airflow-vm/           Airflow VM, its service account, persistent data disk,
│   │   └── scripts/          daily snapshots, IAP firewall rule, startup script
│   ├── dvc-bucket/           DVC remote bucket, one prefix per environment
│   ├── dvc-access/           who may read and write it
│   └── github-ci/            CI's login (workload identity federation) and account,
│                             and an environment's state bucket
├── bootstrap/
│   ├── production/           a Terraform root per environment, applied by hand:
│   └── staging/              CI's login and the DVC bucket, which outlive a destroy
├── envs/
│   ├── production/           a Terraform root: backend, providers, variables, and
│   │                         the modules wired together (main.tf). CI applies it.
│   └── staging/              the same, in its own project, for testing branches
└── gcp/bootstrap.sh          the model pipeline's earlier setup script (not Terraform)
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

## Deploying, stopping, destroying

All by hand, from GitHub Actions (Run workflow) or `gh`:

```bash
# terraform apply, then deploy: brings a stopped or destroyed environment back
gh workflow run deploy-data-pipeline.yml --ref my-branch -f environment=staging
gh workflow run deploy-data-pipeline.yml --ref main -f environment=production

# Save costs (confirm = the environment's name)
gh workflow run infra-teardown.yml -f environment=staging -f action=stop -f confirm=staging
gh workflow run infra-teardown.yml -f environment=staging -f action=destroy -f confirm=staging
```

- **stop** stops the Airflow VM, nearly all the cost: only its disks are billed (about
  $6 a month). The next deploy starts it and picks up where it left off. Locally:
  `terraform apply -var stopped=true`.
- **destroy** is `terraform destroy` of `envs/<environment>/`: everything there, including
  Airflow's database (the disk's daily snapshots outlive it, 7 days). The DVC bucket and
  its data versions stay: they're in `bootstrap/<environment>/`. The next deploy starts
  Airflow from scratch. Running `terraform destroy` locally is the same.

A deploy of a staging branch also applies that branch's Terraform to staging, so infra
changes can be tested before merging too.

## CI's login (bootstrap)

`bootstrap/<environment>/` holds what must outlive `envs/<environment>/`: the workload
identity pool that GitHub logs in through, `pp-github-ci` (owner of its project) and the
DVC bucket. It's apart from `envs/` so a destroy never locks CI out or deletes data
versions; `envs/` only grants the VM access to the bucket. GCP only accepts this
repository's jobs in the GitHub environment of the same name, and production only from
`main`. `.github/actions/gcp-login` has each environment's login values
(`terraform output github_actions`).

It changes rarely, and only by hand: `cd infra/bootstrap/<environment> && terraform apply`.
Setting up a new environment: create the project, apply its bootstrap, then deploy.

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

Useful outputs: `terraform output airflow_vm` (SSH command) and `dvc_remote`.
