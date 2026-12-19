# Monitoring verification — 2026-12-19

Source: operator-provided CloudShell/SSM output. CI status checked through GitHub.

| Check | Observed result |
|---|---|
| Prometheus config | promtool SUCCESS, one rule file with seven rules (three recordings, four alerts) |
| Direct target 1 | 10.42.1.46:8000: up, no error |
| Direct target 2 | 10.42.0.74:8000: up, no error |
| HighErrorRate / HighP95Latency / DatabaseUnavailable | inactive, health ok |
| ReplicaUnavailable | pending, health ok, on initial evaluation despite two discovered healthy targets; confirm it clears after the next rule evaluations |
| Grafana | 12.1.1, database ok |
| Prometheus datasource | uid prometheus, internal ClusterIP DNS |
| Dashboard | CSS4003 — Printing Queue, uid printing-queue-prod; six panels provisioned |
| Shared database gauge | max(print_jobs_total) = 5 |
| Verification script | MONITORING VERIFICATION PASSED |
| CI | [8/8 successful jobs](https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform/actions/runs/50469049760), including real promtool synthetic healthy/breached threshold tests |

The dashboard provisioning and health were verified through the API, not a screenshot. Alert rule unit tests are synthetic, not evidence that production deliberately experienced a threshold breach. No external notification delivery is claimed.
