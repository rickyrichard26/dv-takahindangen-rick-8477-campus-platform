# Backup and restore verification — 2026-12-19

Source: operator-provided AWS CloudShell / SSM output, not fabricated or independently executed from this repository.

| Check | Observed result |
|---|---|
| k3s server + agent | 2/2 Ready |
| MySQL StatefulSet / PVC | 1/1 Running; 5 GiB Bound |
| Backup CronJob | `22 3 * * *`, Etc/UTC |
| S3 backup lifecycle | Enabled, 7-day expiry |
| Dedicated role migration | SSM SecureString created, MySQL backup role configured, ConfigMap updated, CronJob patched |
| Manual Job from CronJob | `backup-fixed-20261219084556`, Complete 1/1, 16s |
| Connection retry | First connection refused (2003), subsequent attempt succeeded |
| S3 object | `mysql/campus-20261219T084615Z.sql.gz`, 884 bytes |
| gzip validation | Passed |
| SHA-256 | `aca0ecd2b58ec44eb0334e84c4980cc282dc54ccb423dfc05436a1b898baee53` |
| Restore | Isolated MySQL pod: `campus.print_jobs` row count = 4 |
| Import + count timing | 0s, integer-second precision; excludes pod startup and download, **not end-to-end RTO** |
| Cleanup | Temporary pod, secret and network policy deleted |
| Production data | Restore script did not use production database or PVC |
| CI | [7/7 successful jobs](https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/50466450744), including actual MySQL 8.4.6 integration |

Outstanding: observe an automatic scheduled successful backup after the fix; import the operator-created backup SSM parameter into the existing Terraform state before applying a full infrastructure plan; merge the reviewed draft PR. The restore drill checks schema and row count, not all individual field values.
