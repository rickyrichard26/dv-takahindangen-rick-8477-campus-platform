# Defence runbook | 3–5 minute recorded demo, 7 minute presentation

Record your actual live session. Never show AWS credentials, SSM decrypted strings, kubeconfig, Terraform state, or admin passwords.

## 0:00–0:35 — Introduce the application

"My project is Printing Queue, a FastAPI service managing print jobs, backed by self-hosted MySQL and S3 attachments. I deploy it on two k3s EC2 nodes in my own VPC. My personal prefix, CIDR, password policy, HPA thresholds, alerts, schedule and retention are documented in VARIANT.md."

Show the repository and VARIANT.md.

## 0:35–1:30 — Kubernetes and AWS

On the authorized server:

```bash
k3s kubectl get nodes -o wide
k3s kubectl -n printing-queue get deploy,sts,pods,svc,ingress,hpa,cronjob,pvc
k3s kubectl -n observability get deploy,pods,pvc
```

Point out Ready server + agent, two app replicas, MySQL StatefulSet and 5Gi PVC, HPA 50%, and the 03:22 UTC CronJob. Visit /info and /readyz through the app's working access path. The cluster has a single control plane and single database, not complete HA.

## 1:30–2:20 — Backup & restore

Show docs/verification/backup-restore-20261219.md and actual backup objects:

```bash
aws s3 ls s3://dv-takahindangen-rick-8477-backups-851725525180/mysql/
```

Explain: dedicated backup identity, daily schedule, 7-day lifecycle, successful manual CronJob-derived Job in 16 seconds, validated gzip and four rows restored into an isolated database. Do not claim an end-to-end 0-second RTO or drop production data.

## 2:20–3:15 — Monitoring & logging

Show the recorded verification output / dashboard if accessible. Two Prometheus app targets up; configured 1% error and 700ms p95 thresholds; two Loki requests traced to separate pods. Grafana is reachable only through authorized port-forwarding.

## 3:15–4:00 — CI and Terraform

Show [successful 9-job CI](https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/50472513144) and [prior failed Trivy gate](https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/48017211166). Explain how OS updates fixed findings, that deployment only runs for trusted pushes, and that the prod approval/temporary Learner Lab credentials still require live validation. Show the sanitized Terraform recovery evidence (26 resources imported, no AWS resources intentionally replaced).

## 4:00–4:30 — Limitations and close

"Core platform is demonstrated. Remaining tests include approved CD/release and rollback, HPA load, node failure, negative DB privileges and credential rotation, richer node/database metrics, and a clean full Terraform plan. I preserved the live resources rather than destroy them immediately before defence. The report states what was actually verified."

## Typical oral questions

- Why k3s? A lightweight Kubernetes distribution suitable for existing Learner Lab VMs; no managed EKS control-plane cost.
- Why separate buckets? Backup expiration must not delete application attachments; shared object storage works across replicas.
- Why a dedicated backup account? Limit dump access, separate reporting and application credentials.
- Why Loki labels exclude request IDs? Request IDs are high-cardinality; keep them in JSON and query with LogQL.
- Why import instead of reapplying? Terraform state maps configuration to actual AWS resources; empty state can propose duplicates or replacement. Reviewing plan prevented destructive action.
- Why immutable tags and digest? Identifies a specific image, supports controlled rollback. A GitHub release does not itself prove deployment.
- Why no final destroy? Data preservation until after evidence/defence; cleanup requires review and approval.
