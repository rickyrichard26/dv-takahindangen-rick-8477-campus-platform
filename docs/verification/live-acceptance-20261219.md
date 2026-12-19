# Live acceptance evidence — 2026-12-19

Actual operator CloudShell / SSM output, sanitized (no credentials, raw state or personal job data). The AWS Academy lab uses two existing EC2 instances, no additional EC2/NAT/database purchased. All test workloads target the CSS4003 project, not CSS4005.

## Core platform, DB privilege and isolation

SSM command `efe03289-2b16-491c-9138-92ac32f20ebc`: Success.
- Two ready app pods on different nodes; both `/info` reported MySQL, S3, version 0.1.0 and the personal owner. Both `/readyz` returned DB and storage true. Running uid and gid 10001 (non-root).
- Private agent has no public IPv4; database headless ClusterIP service 3306. Web SG exposes 80/443, 22 only from configured /32, cluster SG self-reference only. Allowed application pod connected to MySQL, temporary unlabeled pod resolved MySQL DNS but connect_ex returned 111. NetworkPolicy denial verified; laptop-specific public connection test remains unverified.
- ECR SHA tags: f022738 (116,611,050 bytes); 97782b3 and 537123a share digest sha256:5efe73cecb188db4cbda9ac7f67cc11087ed7d4f28ef7748adea15513591fbae (116,611,085 compressed bytes, 111.21 MiB). Full-SHA release tag still requires CD evidence.
- Six SecureString values matched Kubernetes Secrets; DB password policy checked without printing values. `app_ro`, `app_rw`, backup could SELECT. `app_rw` zero-row UPDATE succeeded; app_ro/backup UPDATE denied; all three denied access to mysql.user.

SSM command `74d93287-c1d6-4f6e-9c4a-e6aa272ef600`: Success. Admin created and dropped isolated scratch table; app_ro INSERT denied; app_rw INSERT/UPDATE/DELETE allowed; app_rw DROP TABLE denied. MySQL validate_password length 15, policy MEDIUM, mixed_case_count 1, number_count 1, special_char_count 0. ERROR 1819 correctly rejected weak scratch credential. App endpoint rejected weak and uppercase-only long examples. Strong non-symbol example is corrected in subsequent script; positive endpoint proof pending actual rerun.

## HPA HTTP load
SSM command `ac1f9d0c-80eb-4287-b35a-9fb3a41ba26f`: Success.

```
Baseline: CPU 3% / target 50%, replicas 2, min 2, max 6
current=2 desired=4 cpu=158% ready=2
current=2 desired=4 cpu=158% ready=4
current=4 desired=6 cpu=194% ready=6
current=6 desired=6 cpu=103% ready=6
HTTP 200: 19802; failed: 0; duration: 100 seconds
HPA peak desired=6 peak_ready=6 baseline=2
HPA SCALE-UP VERIFIED
```

Bounded load was GET /info, no data writes. After stabilization the application was observed at 2/2 again during monitoring verification below. No HPA configuration was changed.

## Resource monitoring and alert firing

SSM command `6283a51d-0318-471c-958a-994abd02c82b`: Success. A read-only exporter uses Metrics API (list nodes), namespace pod status API (list pods), and app_ro direct MySQL. No hostPath mounts or extra VMs; restricted ClusterIP and ingress policy. Existing Prometheus, Grafana and Loki PVCs were preserved.

- Prometheus config and 8 rules passed validation; two healthy app scrape targets.
- Five alert rules: high 5xx, p95 latency, replica unavailable, DB unavailable, resource exporter unavailable.
- Grafana datasource and 12 provisioned panels: original 6 + node CPU, node memory, app restart count, pod readiness, MySQL exporter health, MySQL connections.
- css4003_kubernetes_metrics_up=1, css4003_mysql_up=1. Node CPU cores sampled agent=0.164197922, server=0.546629552.
- Controlled exporter pause: alert PrintingQueueResourceExporterUnavailable pending then firing; exporter restored to 1/1 and alert recovery verified. App stayed 2/2. Database/app were not modified by the alert drill.

```
RESOURCE EXPORTER VERIFIED: direct MySQL + two node metrics + pod statuses
MONITORING VERIFICATION PASSED
FIRING VERIFIED
ALERT RECOVERY VERIFIED
app 2/2
css4003-resource-exporter 1/1
```

Evidence scripts: `ops/verify-final-live.sh`, `ops/verify-acceptance-extra.sh`, `ops/cloudshell-install-resource-exporter.sh`, `ops/verify-resource-alert.sh`; configuration `k8s/monitoring/resource-exporter.yaml` and `k8s/monitoring/printing-queue.json`.
