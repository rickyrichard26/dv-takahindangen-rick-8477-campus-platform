# Printing Queue - final project report
**CSS4003 DevOps 2 | My Service in Production**  
**Student:** Ricky Richard Takahindangen (78831)  
**Date:** 19 December 2026

## Personal variant and submission snapshot
The Printing Queue application is a FastAPI service for recording print jobs, tracking pages and status, and storing attachments. The platform uses AWS Academy Learner Lab and a self-hosted two-node k3s cluster. This report distinguishes observed evidence, implemented configuration and remaining validation.

| Variant field | Required value | Applied in |
| --- | --- | --- |
| theme | Printing queue | APP_NAME, print_jobs, /api/jobs |
| resource_prefix | dv-takahindangen-rick-8477 | AWS resource tags and names; project namespace |
| vpc_cidr | 10.40.0.0/16 | Terraform network.tf |
| db_engine | mysql | MySQL 8.4.6 StatefulSet |
| clickhouse_required | no | No analytics requirement |
| cluster | k3s-2-nodes | One server, one agent |
| logging_stack | loki-alloy | Loki + Alloy in observability |
| password_min_length | 15 | App policy, DB configuration and CI |
| password_require_symbol | no | App validation / DB policy |
| hpa_cpu_target | 50% | HPA: min 2, max 6 |
| alert_error_rate_pct | 1% | Prometheus alert rule |
| alert_p95_ms | 700 ms | Prometheus alert rule |
| backup_cron_utc | 22 3 * * * | 03:22 UTC daily |
| backup_retention_days | 7 | S3 lifecycle policy |

- Implementation snapshot: 092be0822b25e7679129ef320fd10f4502418fe8
- Repository: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform
- The latest work is on draft PR #21 (fix/css4003-readiness-20261219). Main is protected. The final tag and deployment of the latest CI/CD workflow have not yet been confirmed.

## Cloud network and architecture
AWS us-east-1; own VPC, public ingress subnet and private agent subnet. Terraform provisions the network, EC2 bootstrap, IAM instance-profile references, registry, object-storage configuration and SSM placeholders.

See architecture diagram in README.md.

| Resource | Observed / configured |
| --- | --- |
| VPC | vpc-0a467631cc617b497 \| 10.40.0.0/16 |
| Public subnet | 10.40.1.0/24 \| Internet Gateway default route |
| Private subnet | 10.40.2.0/24 \| NAT Gateway default route |
| k3s server | i-0f8da37e1915d27f0 \| t3.medium \| 10.40.1.62 |
| k3s agent | i-0792c0b047c342a8f \| t3.medium \| 10.40.2.166 |
| Identity | LabInstanceProfile / LabRole; both Ubuntu instances SSM Online |
| Firewall | Web SG 80/443, SSH operator /32; cluster SG self; DB only headless ClusterIP service |

- Web SG allows HTTP/HTTPS and SSH from one /32; agent has no public IPv4. MySQL headless ClusterIP. App pod reached MySQL; unlabeled test pod failed (connect_ex 111). Laptop external DB test remains pending.
- Files: terraform/network.tf, terraform/security.tf, terraform/compute.tf, terraform/storage.tf. Bootstrap scripts are under terraform/templates/.

## Git workflow, container registry and security
The repository uses issues, feature branches, PRs, protected main and conventional commits. GitHub inspection verified 10 merged PRs (#2, #4, #6, #8, #10, #12, #14, #16, #18, #20), spanning 25 November to 14 December 2026.

| Check | Evidence or status |
| --- | --- |
| Branch protection | Active protect-main ruleset: PR required, deletion/non-fast-forward blocked; six required checks. Required independent approving-review count is 0. |
| CI, latest reconciled commit | Prior run 50472513144: all nine CI jobs passed. Run 50475467014: eight passed (including local Compose); IaC gate flagged code-only ConfigMap. Source separated from manifest; latest fix run pending. Deploy skipped. |
| Failure and remediation | Run 48017211166 failed Trivy with 7 HIGH findings (OpenSSL/zstd); Dockerfile apt upgrade and dependency updates were added; later tested scan passed. Run 48015215849 failed pip-audit. |
| Containers | Multi-stage patched python:3.12-slim, non-root UID/GID 10001 verified live. Local MySQL Compose smoke (CI test job 155745775464) passed. |
| ECR | Immutable ECR, AES256, scan-on-push. f022738: 116,611,050 bytes. Tags 97782b3/537123a share 116,611,085 compressed bytes (111.21 MiB). |
| Release status | One GitHub Release (v0.1.0) confirmed; three-release requirement not completed. |
| CD implementation | CI gates precede main/tag deploy job; environment prod; immutable full SHA / semver tag + digest; SSM targeted rolling deployment and automatic rollback logic. No live execution of new CD pipeline claimed. |

- Security gates use Trivy HIGH/CRITICAL with ignore-unfixed for image scanning (known exception). Gitleaks uses full-history checkout. Learner Lab cannot create OIDC role; short-lived environment credentials are the documented alternative, never permanent credentials.
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/rules/28077710 ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/48017211166 ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/50472513144 ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/releases/tag/v0.1.0

## Kubernetes, MySQL and secret management
The runtime was inspected using AWS SSM and k3s kubectl. Both nodes reported Ready; the service was running when inspected on 19 December.

| Workload or control | Status from observed output and configuration |
| --- | --- |
| Cluster | 2 Ready nodes (server control-plane and agent), k3s v1.37.3+k3s1 |
| App | Deployment 2/2 Ready, pods on different nodes; ClusterIP Service; Traefik Ingress; resource requests/limits; /healthz and /readyz probes. |
| HPA | CPU target 50%, min 2/max 6. Live 100s GET /info test: 19,802 HTTP 200, 0 failed; 2 -> 4 -> 6 Ready, then observed back at 2/2. |
| Database | Self-hosted mysql:8.4.6, StatefulSet mysql 1/1, headless service 3306, 5 GiB Bound local-path PVC. |
| Roles | Admin DDL, app_rw INSERT/UPDATE/DELETE allowed; app_ro INSERT and app_rw DROP TABLE denied on isolated scratch table. Backup SELECT succeeds, UPDATE denied. Scratch cleaned. |
| Secrets | All six SSM SecureStrings verified equal to K8s Secrets without printing values. Pods read mounted files; Grafana password currently in K8s Secret. |
| Attachment storage | Private AES256 S3 bucket created. Operator confirmed cutover and cross-replica test success; raw hash/object evidence not retained in this report. |
| Fault tolerance | Deployment has maxUnavailable=0, maxSurge=1 and topology spread. Node drain/failure drill, continuous rolling update and explicit rollback still require live evidence. |

- MySQL MEDIUM policy length 15, mixed case and digit required, symbols 0; weak password rejected (ERROR 1819). App endpoint rejects weak/uppercase-only examples; strong example corrected. Rotation and laptop-specific external DB check pending.
- Local-path PVC is node-local storage; a single MySQL instance and control-plane are limitations, not a highly available database.

## Backup and isolated restoration
A failed automatic backup was diagnosed, a dedicated account created, and a client incompatibility fixed. The repaired CronJob template was exercised manually before an isolated restore.

| Check | Actual result |
| --- | --- |
| Schedule / retention | 22 3 * * * (Etc/UTC); seven-day enabled S3 lifecycle |
| Failure | Init:Error from transient MySQL connection refusal and unsupported mysqldump connect-timeout variable |
| Fix | Dedicated backup account and SSM SecureString; bounded retry; removed unsupported dump flag; CronJob migrated |
| Manual Job | backup-fixed-20261219084556: Complete 1/1 in 16s |
| S3 object | mysql/campus-20261219T084615Z.sql.gz |
| Backup integrity | 884 compressed bytes; gzip validated |
| SHA-256 | aca0ecd2b58ec44eb0334e84c4980cc282dc54ccb423dfc05436a1b898baee53 |
| Restore result | RESTORE VERIFIED: isolated campus.print_jobs row count=4 |
| Timing | 0s integer-second import + count verification; excludes startup and download, not end-to-end RTO |
| Isolation | Temporary pod, Secret and NetworkPolicy cleaned up; production DB and PVC not used |

- Verification proves a valid backup file and restored schema/row count in a disposable database, not a full production drop-and-restore drill or an observed post-fix automatic schedule. Restore and backup scripts have usage and non-zero failure handling.
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/092be0822b25e7679129ef320fd10f4502418fe8/docs/verification/backup-restore-20261219.md ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/092be0822b25e7679129ef320fd10f4502418fe8/docs/adr/0001-backup-user.md

## Monitoring and centralized logging
Prometheus, Grafana, Loki and Alloy were installed in a private observability namespace; associated PVCs were observed Bound. The application is directly scraped on both replicas and produces structured JSON request logs.

| Component | Verified results |
| --- | --- |
| Prometheus | promtool: eight rules (three recording, five alerting). Two app targets up, lastError empty. Direct MySQL exporter and Kubernetes metrics API both up=1. |
| Thresholds | 5xx >1%, p95 >700 ms, replica/DB availability and exporter availability. Actual exporter outage drill: pending -> firing -> recovered; app remained 2/2. |
| Grafana | 12.1.1 healthy, Prometheus datasource; 12 panels: original RED/status/DB, plus node CPU/memory, restart/readiness, direct MySQL health/connections. |
| Loki / Alloy | Seven-day Loki retention configured; filesystem local-path PVC 3 GiB. Alloy API discovery scoped to printing-queue, logs across both nodes. |
| Request from agent | css4003-loki-1797671854-12188 \| GET /info \| HTTP 200 \| 0.7 ms |
| Request from server | css4003-loki-1797671860-23992 \| GET /info \| HTTP 200 \| 0.6 ms |
| Grafana Loki | Datasource health OK; centralized log dashboard with two panels. LOGGING VERIFICATION PASSED. |

```logql
{namespace="printing-queue", pod="app-6bdb7bf46-fnmzr"}
| json | request_id="css4003-loki-1797671854-12188"
```

- Read-only exporter uses Metrics API, namespace pod status and app_ro MySQL. Node CPU sampled agent 0.164 and server 0.547 cores. Alert fired then recovered. The two replica logs are actual live checks.
- Live acceptance evidence (HPA, privileges, exporters, alert): https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/2c88171c0c84828b5fa660017f7484a1effaa2c5/docs/verification/live-acceptance-20261219.md
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/092be0822b25e7679129ef320fd10f4502418fe8/docs/verification/monitoring-20261219.md ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/092be0822b25e7679129ef320fd10f4502418fe8/docs/verification/logging-20261219.md

## Terraform state recovery and cost
The original CSS4003 local state was not found in CloudShell; the Movie Nights project has a separate state and was not touched. A dedicated recovery checkout imported existing resources instead of rebuilding the active platform.

| IaC evidence | Status |
| --- | --- |
| Terraform 1.9.8 | Requirements >=1.5; locked AWS 5.100.0 and random 3.9.1 providers |
| Recovered state | 26 managed resources imported, including six SSM entries and original k3s token; 3 data sources |
| Initial plan | 6 create / 3 update / 4 delete; four replacement proposals (both EC2s, key pair, token). Not applied. |
| Reconciliation | Both S3 buckets verified; two Terraform-only entries added (28 managed entries total). Reconciled plan: 0 create, 3 in-place updates, 0 delete or replacement. EC2 metadata/root blocks and backup SSM description/tags differ. No full apply. |
| State safety | Confidential local state and plan files excluded from Git; no destroy/recreate demonstration claimed. |

| Illustrative 730-hour month (USD) | Calculation | Estimate |
| --- | --- | --- |
| 2 EC2 t3.medium | 2 x 730 x $0.0418 | $61.03 |
| NAT Gateway | 730 x $0.045 | $32.85 |
| 2 public IPv4 addresses | 2 x 730 x $0.005 | $7.30 |
| 2 x 20 GiB gp3 root disks | 40 x $0.08 | $3.20 |
| Fixed-resource estimate | Excludes variable charges | $104.38 |

- Estimate only: not actual billing, not a saved AWS Pricing Calculator estimate; excludes NAT data processing, transfer, ECR, S3 requests/storage, CPU surplus credits, tax and discounts. Learner Lab credits are limited. Resources were kept running for defence; no teardown claimed. Stop the lab when not needed; NAT/EIP/storage may still cost credits. Explicitly approve cleanup only after exporting required evidence/data.
- Rate sources: https://aws.amazon.com/ec2/instance-types/t3/ ; https://aws.amazon.com/vpc/pricing/ ; https://docs.aws.amazon.com/emr/latest/ManagementGuide/emr-plan-storage-compare-volume-types.html
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/bcc2094736519608f3160d3140c77bf39be78c22/docs/verification/terraform-recovery-20261219.md

## Acceptance checklist and defence
The following is the current honest acceptance status against the 13 required assignment components, based on observed CloudShell/SSM output, repository inspections, and successful CI logs.

| Requirement | Current status and remaining proof |
| --- | --- |
| 5.1 Linux operations | Implemented - backup/restore/health scripts, bootstrap, troubleshooting; scheduled fix observation pending. |
| 5.2 Git workflow | Partial - protected main, 10 merged PRs, changelog and 1 release; 3 semver releases not complete. |
| 5.3 Cloud & network | NetworkPolicy denial verified; agent no public IPv4 and SG restricted. Laptop external DB attempt pending. |
| 5.4 Docker & registry | Non-root, immutable tags, 111.21 MiB compressed ECR, local CI Compose smoke passed. |
| 5.5 Kubernetes | HPA verified 2->6, 19,802 HTTP 200, zero failed; node drain, rolling update and rollback pending. |
| 5.6 Database | Dedicated backup, isolated restore, exact negative privileges and weak-password rejection verified; scheduled fix observation pending. |
| 5.7 Secrets | All six SSM/K8s values matched; rotation and Grafana cloud-secret storage pending. |
| 5.8 CI security | Prior gates passed, latest code-only ConfigMap flagged; fix pending CI. Required six checks active. |
| 5.9 Monitoring | Verified: 12 panels, node/MySQL exporter, live alert firing and recovery. |
| 5.10 Logging | Verified two replicas + request-ID query, 7-day configuration. |
| 5.11 CI/CD | Implemented; prod approval and end-to-end merge/tag CD/rollback unverified. |
| 5.12 IaC | Partial - 26 imports + 2 state-only entries, zero-destroy plan verified (0/3/0); zero-change plan/destroy-apply test pending. |
| 5.13 Documentation | Five ADRs, evidence, report and cost estimate; final tag, pricing calculator artifact, recorded video pending. |

- Defence priorities: show kubectl get nodes; app pods, HPA and PVC; GET /info and /readyz; show completed backup and S3 list; Grafana/Prometheus targets, Loki request_id queries; successful CI and failed Trivy run. Explain why k3s, separate buckets, scoped logs and state recovery.
- Repository evidence snapshot: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/tree/092be0822b25e7679129ef320fd10f4502418fe8
- Course source: CSS4003 DevOps 2 - Final Project, My Service in Production, provided assignment PDF (sections 4-7).
