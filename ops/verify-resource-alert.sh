#!/usr/bin/env bash
# Demonstrate actual Prometheus firing and recovery by pausing only the dedicated monitoring exporter.
set +x
set -euo pipefail
umask 077
[[ "$#" == 1 && "$1" == --drill ]] || { echo "Usage: $0 --drill"; exit 2; }
K=(k3s kubectl)
"${K[@]}" get node dv-takahindangen-rick-8477-server dv-takahindangen-rick-8477-agent >/dev/null
name=css4003-resource-exporter
ns=printing-queue
[[ "$("${K[@]}" -n "$ns" get deploy "$name" -o jsonpath='{.status.readyReplicas}')" == 1 ]]
tmp=$(mktemp -d)
pid=""
scaled=0
cleanup() {
 if (( scaled )); then "${K[@]}" -n "$ns" scale deploy "$name" --replicas=1 >/dev/null || true; fi
 [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
 rm -rf "$tmp"
}
trap cleanup EXIT
"${K[@]}" -n observability port-forward --address 127.0.0.1 svc/prometheus 19091:9090 >"$tmp/pf.log" 2>&1 & pid=$!
url=http://127.0.0.1:19091
for _ in {1..20}; do curl -fsS --max-time 3 "$url/-/ready" >/dev/null 2>&1 && break; sleep 2; done
curl -fsS "$url/api/v1/rules" | jq -e 'any(.data.groups[].rules[]; .name=="PrintingQueueResourceExporterUnavailable")' >/dev/null
echo "=== ALERT FIRING DRILL: dedicated monitoring exporter only ==="
scaled=1
"${K[@]}" -n "$ns" scale deploy "$name" --replicas=0
fired=0
for _ in {1..22}; do
 result=$(curl -fsS --max-time 5 "$url/api/v1/alerts")
 jq -c '[.data.alerts[]|select(.labels.alertname=="PrintingQueueResourceExporterUnavailable")|{name:.labels.alertname,state,activeAt}]' <<< "$result"
 if jq -e 'any(.data.alerts[]; .labels.alertname=="PrintingQueueResourceExporterUnavailable" and .state=="firing")' <<<"$result" >/dev/null; then fired=1; break; fi
 sleep 5
done
"${K[@]}" -n "$ns" scale deploy "$name" --replicas=1
"${K[@]}" -n "$ns" rollout status deploy/"$name" --timeout=120s
scaled=0
(( fired == 1 )) || { echo "Alert firing not verified"; exit 1; }
echo "FIRING VERIFIED"
for _ in {1..22}; do
 result=$(curl -fsS --max-time 5 "$url/api/v1/alerts")
 if jq -e 'all(.data.alerts[]; .labels.alertname!="PrintingQueueResourceExporterUnavailable")' <<< "$result" >/dev/null; then echo "ALERT RECOVERY VERIFIED"; break; fi
 sleep 5
done
"${K[@]}" -n "$ns" get deploy app "$name"
echo "Application and MySQL were not modified by the alert drill."
