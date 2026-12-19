# Printing Queue | CSS4003 DevOps 2

Ricky Richard Takahindangen (78831) — AWS Academy Learner Lab, us-east-1.

Manage printing jobs (`/api/jobs`), page counts, status and file attachments. The service is a FastAPI app backed by self-hosted MySQL and shared private S3 storage. This repository is the production-platform project, not a managed database service.

- [Personal variant](VARIANT.md)
- [Final project report](REPORT.md)
- [Defence runbook](docs/DEFENCE.md)
- [Verified backup & restore](docs/verification/backup-restore-20261219.md)
- [Verified monitoring](docs/verification/monitoring-20261219.md)
- [Verified logging](docs/verification/logging-20261219.md)
- [Terraform state recovery](docs/verification/terraform-recovery-20261219.md)
- [CI/CD run](https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/50472513144) — 9 CI jobs passed; deploy skipped on PR
- [Architecture decisions](docs/adr/) | [Changelog](CHANGELOG.md)

## Architecture

```mermaid
flowchart TB
  U[HTTP client] --> I[Traefik ingress]
  subgraph VPC["AWS us-east-1 VPC 10.40.0.0/16"]
    subgraph Public["Public 10.40.1.0/24"]
      S[k3s server t3.medium]
      I --> A1[App replica]
      N[NAT Gateway]
      S --- A1
    end
    subgraph Private["Private 10.40.2.0/24"]
      K[k3s agent t3.medium]
      A2[App replica]
      M[(MySQL 8.4.6 local-path PVC)]
      K --- A2
      K --> N
    end
    I --> A2
    S <--> K
    A1 --> M
    A2 --> M
    A1 --> P[Prometheus]
    A2 --> P
    F[Alloy] --> L[Loki]
    P --> G[Grafana]
    L --> G
  end
  A1 --> FS[(Private S3 attachments)]
  A2 --> FS
  M --> B[Backup CronJob]
  B --> BS[(Private S3 backups)]
  E[ECR] --> A1
  E --> A2
  Q[SSM SecureString] --> A1
  Q --> A2
  Q --> M
```

Diagram arrows indicate logical service dependencies; database and observability are internal to the cluster, not exposed to the Internet. The observability stack uses existing nodes and local-path PVCs.

## Deploy from zero (new, approved lab only)

Use a separate Terraform working directory and never reuse the CSS4005 state. See the [state recovery runbook](docs/verification/terraform-recovery-20261219.md) if the existing CSS4003 infrastructure is already running. Never apply against an empty state in a populated lab.

1. Activate Learner Lab, use region `us-east-1`, verify `aws sts get-caller-identity` and available credits. Terraform 1.9.8 was used; version >=1.5 required. Use an approved SSH public key and the operator's /32 CIDR in `terraform/terraform.tfvars` (copy the example and edit).
2. In `terraform/`, run `terraform init`, `terraform validate`, `terraform plan -out=review.tfplan`. Review cost and changes. Only apply the saved approved plan in a clean environment; never apply a plan proposing an unintended replacement/deletion. Keep state and plan private.
3. Replace the six SSM SecureString placeholder values with strong, generated values (15+ characters; use a supported alphanumeric or hex alphabet for the SQL init scripts; application SECRET_KEY 32+). Use the private AWS console/CLI, no shell tracing, screenshots or secret values in Git.
4. Publish a non-root image with a Git SHA tag to the project ECR repository. The verified existing image tag was `537123a`; the new CI workflow uses the full SHA. For the existing cluster, S3 attachment storage is already provisioned.
5. On the authorized k3s server, using the repository and the LabInstanceProfile, run the operator scripts:

```bash
bash ops/sync-secrets.sh
bash ops/refresh-ecr-secret.sh
bash ops/deploy.sh <existing-immutable-ECR-tag>
bash ops/install-monitoring.sh --apply
bash ops/install-logging.sh --apply
```

Ensure the MySQL initialization and readiness complete before testing. Existing MySQL volumes require `ops/migrate-backup.sh` rather than reinitialization. **Do not delete production PVCs.**

## Runtime and local development

- `GET /info` — version, owner, serving pod, storage backend
- `GET /healthz` — liveness
- `GET /readyz` — dependency readiness
- `GET /metrics` — Prometheus metrics
- `GET/POST /api/jobs` — list/create print jobs
- `POST/GET /api/jobs/{id}/attachment` — upload/download attachments
- `POST /api/admin/check-password` — policy check

For local development, copy `.env.example` to `.env`, set local secret values, then use the MySQL Compose profile (`docker compose --profile mysql up --build`). Verify the DB URL and `curl http://localhost:8000/readyz`. Run tests and lint via `make venv && make test && make lint`. Local Compose execution is not claimed as a newly verified test.

## Deployment, rollback, monitoring and logging

The CI workflow runs pull-request security gates. A trusted main/tag push can run the deployment job after the gates succeed. Configure GitHub Environment `prod` required reviewer approval first. Learner Lab permits the documented short-lived environment secrets alternative (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, AWS_SESSION_TOKEN). Never expose them in Git, workflow logs or chat. See [ADR 0005](docs/adr/0005-release-deployment.md). Live execution of the new CD job remains pending.

Rollback on the existing server (after authorized release and review):
```bash
k3s kubectl -n printing-queue rollout undo deployment/app
k3s kubectl -n printing-queue rollout status deployment/app
```

Grafana is internal, accessible using authorized local port-forwarding; do not publish dashboards to the Internet.
- Prometheus dashboard uid `printing-queue-prod`: RED, scrape status, DB health.
- Loki dashboard uid `printing-queue-logs`: structured request logs from both replicas.
- Example LogQL: `{namespace="printing-queue",pod="app-6bdb7bf46-fnmzr"} | json | request_id="css4003-loki-1797671854-12188"`.
- Backup daily 03:22 UTC, seven-day retention. Isolated restore confirmed four rows; do not drop the production database.

## Troubleshooting

```bash
k3s kubectl get nodes -o wide
k3s kubectl -n printing-queue get deploy,sts,pods,svc,ingress,hpa,cronjob,pvc -o wide
k3s kubectl -n printing-queue logs deploy/app --tail=30
k3s kubectl -n printing-queue get jobs
k3s kubectl -n observability get pods,pvc
journalctl -u k3s --no-pager -n 50
```

Cost: illustrative fixed-resource estimate ~$104.38 for an always-on 730-hour month before variable transfer/storage/request costs, taxes or Learner Lab credits (see report). Do not force-delete S3/ECR data; approve teardown explicitly after exporting evidence and data.

## Submission status

Verified: running two-node cluster, backup/isolated restore, two app scrape targets and Loki logs from two replicas, and 26 managed Terraform resources imported. The new CD path and full acceptance checks are not all proven; see [REPORT.md](REPORT.md). The demo recording link and final tag must be supplied by the student after recording/freeze.
