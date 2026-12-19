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

- Implementation snapshot: 434051d3a357ea2cb9fe3db32d16c43c1d2d183b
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

- Public access is designed through Traefik; observed ingress addresses were private node IPs. A real external URL check and failed external MySQL connection were not captured in the available evidence. No separate public database service is configured.
- Files: terraform/network.tf, terraform/security.tf, terraform/compute.tf, terraform/storage.tf. Bootstrap scripts are under terraform/templates/.

## Git workflow, container registry and security
The repository uses issues, feature branches, PRs, protected main and conventional commits. GitHub inspection verified 10 merged PRs (#2, #4, #6, #8, #10, #12, #14, #16, #18, #20), spanning 25 November to 14 December 2026.

| Check | Evidence or status |
| --- | --- |
| Branch protection | Active protect-main ruleset: PR required, deletion/non-fast-forward blocked; six required checks. Required independent approving-review count is 0. |
| CI, latest reconciled commit | Nine jobs passed: test, gitleaks, pip-audit, trivy-image, iac-scan, password-policy, MySQL backup integration, monitoring-config and logging-config. Deploy skipped on PR. |
| Failure and remediation | Run 48017211166 failed Trivy with 7 HIGH findings (OpenSSL/zstd); Dockerfile apt upgrade and dependency updates were added; later tested scan passed. Run 48015215849 failed pip-audit. |
| Containers | Multi-stage python:3.12-slim Dockerfile; patched OS packages; non-root UID 10001; healthcheck. Compose configuration exists; no current local compose test result captured. |
| ECR | Immutable app repository, scan-on-push enabled, AES256. Observed tags f022738, 97782b3 and 537123a; deployed image was observed as 537123a. |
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
| HPA | CPU target 50%, min 2 / max 6; observed CPU 2% / 50%, two replicas. Scale-up under load not demonstrated. |
| Database | Self-hosted mysql:8.4.6, StatefulSet mysql 1/1, headless service 3306, 5 GiB Bound local-path PVC. |
| Roles | admin, app_rw, app_ro, distinct backup account. The app uses app_rw; backup uses least-privilege SELECT/SHOW VIEW/TRIGGER. Actual denied INSERT/DROP checks and app_rw DDL exception remain open. |
| Secrets | Six SecureString parameters (root, admin, app_rw, app_ro, backup, app secret key). Sync script creates K8s Secrets; app reads mounted *_FILE secrets. Grafana admin password has its own K8s Secret. |
| Attachment storage | Private AES256 S3 bucket created. Operator confirmed cutover and cross-replica test success; raw hash/object evidence not retained in this report. |
| Fault tolerance | Deployment has maxUnavailable=0, maxSurge=1 and topology spread. Node drain/failure drill, continuous rolling update and explicit rollback still require live evidence. |

- Database password policy is configured for variant length 15 with no symbol requirement; endpoint/CI gate passed. Dedicated credential rotation to app, negative DB grants test and independent remote reachability are not claimed.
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
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/434051d3a357ea2cb9fe3db32d16c43c1d2d183b/docs/verification/backup-restore-20261219.md ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/434051d3a357ea2cb9fe3db32d16c43c1d2d183b/docs/adr/0001-backup-user.md

## Monitoring and centralized logging
Prometheus, Grafana, Loki and Alloy were installed in a private observability namespace; associated PVCs were observed Bound. The application is directly scraped on both replicas and produces structured JSON request logs.

| Component | Verified results |
| --- | --- |
| Prometheus | promtool check succeeded: seven rules (three recording, four alerting). Two app targets up, lastError empty. |
| Thresholds | 5xx rate >1%; p95 response latency >700 ms; replica and DB availability. Three alerts inactive, replica alert initially pending. CI synthetic rule tests passed. |
| Grafana | 12.1.1 / database OK; Prometheus datasource connected. Six panels: rate, 5xx%, p95, replica status, DB health, DB records (max shared count=5). |
| Loki / Alloy | Seven-day Loki retention configured; filesystem local-path PVC 3 GiB. Alloy API discovery scoped to printing-queue, logs across both nodes. |
| Request from agent | css4003-loki-1797671854-12188 \| GET /info \| HTTP 200 \| 0.7 ms |
| Request from server | css4003-loki-1797671860-23992 \| GET /info \| HTTP 200 \| 0.6 ms |
| Grafana Loki | Datasource health OK; centralized log dashboard with two panels. LOGGING VERIFICATION PASSED. |

```logql
{namespace="printing-queue", pod="app-6bdb7bf46-fnmzr"}
| json | request_id="css4003-loki-1797671854-12188"
```

- Prometheus node metrics and a dedicated DB exporter, node CPU/memory/restart dashboard panels and deliberately firing a live production alert remain incomplete. The reported two replica logs are genuine live checks, not a test of every system pod.
- Evidence: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/434051d3a357ea2cb9fe3db32d16c43c1d2d183b/docs/verification/monitoring-20261219.md ; https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/blob/434051d3a357ea2cb9fe3db32d16c43c1d2d183b/docs/verification/logging-20261219.md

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
| 5.3 Cloud & network | Partial - network and identity confirmed; external DB denial test pending. |
| 5.4 Docker & registry | Partial - immutable SHA images and non-root build; exact image size and local Compose proof pending. |
| 5.5 Kubernetes | Partial - live 2-node cluster and HPA; load, node failure, continuous rolling update and rollback pending. |
| 5.6 Database | Partial - dedicated backup account, isolated restore; negative privilege tests and scheduled fix observation pending. |
| 5.7 Secrets | Partial - six SSM values + sync; rotation evidence and Grafana cloud-secret storage pending. |
| 5.8 CI security | Verified gates, failed scan and later passed run; required six checks active. |
| 5.9 Monitoring | Partial - app RED dashboard/rules verified; node/DB exporters and live firing pending. |
| 5.10 Logging | Verified two replicas + request-ID query, 7-day configuration. |
| 5.11 CI/CD | Implemented; prod approval and end-to-end merge/tag CD/rollback unverified. |
| 5.12 IaC | Partial - 26 imports + 2 state-only entries, zero-destroy plan verified (0/3/0); zero-change plan/destroy-apply test pending. |
| 5.13 Documentation | Five ADRs, evidence, report and cost estimate; final tag, pricing calculator artifact, recorded video pending. |

- Defence priorities: show kubectl get nodes; app pods, HPA and PVC; GET /info and /readyz; show completed backup and S3 list; Grafana/Prometheus targets, Loki request_id queries; successful CI and failed Trivy run. Explain why k3s, separate buckets, scoped logs and state recovery.
- Repository evidence snapshot: https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/tree/434051d3a357ea2cb9fe3db32d16c43c1d2d183b
- Course source: CSS4003 DevOps 2 - Final Project, My Service in Production, provided assignment PDF (sections 4-7).
