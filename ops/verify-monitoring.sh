#!/usr/bin/env bash
# Verify both scrape targets, loaded alert rules, and provisioned Grafana dashboard.
# Only localhost port forwards and GET requests; no production writes.
set -euo pipefail
umask 077
K=(k3s kubectl)
NS=observability
tmp=$(mktemp -d)
pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  rm -rf "$tmp"
}
trap cleanup EXIT

"${K[@]}" -n "$NS" exec deploy/prometheus -- /bin/promtool check config /etc/prometheus/prometheus.yml
"${K[@]}" -n "$NS" port-forward --address 127.0.0.1 svc/prometheus 19090:9090 >"$tmp/prometheus.log" 2>&1 &
pids+=("$!")
"${K[@]}" -n "$NS" port-forward --address 127.0.0.1 svc/grafana 13000:3000 >"$tmp/grafana.log" 2>&1 &
pids+=("$!")
prom=http://127.0.0.1:19090
grafana=http://127.0.0.1:13000
for port in "$prom/-/ready" "$grafana/api/health"; do
  ready=0
  for attempt in {1..20}; do
    if curl -fsS --max-time 3 "$port" >/dev/null 2>&1; then ready=1; break; fi
    sleep 2
  done
  if (( ! ready )); then
    echo "Local port-forward failed for $port" >&2
    cat "$tmp/prometheus.log" "$tmp/grafana.log" >&2
    exit 1
  fi
done

# Wait for DNS discovery and scrape of all current replicas.
for attempt in {1..12}; do
  targets=$(curl -fsS "$prom/api/v1/targets")
  count=$(jq '[.data.activeTargets[] | select(.labels.job=="printing-queue" and .health=="up")] | length' <<< "$targets")
  if (( count >= 2 )); then break; fi
  sleep 5
done
jq '.data.activeTargets | map(select(.labels.job=="printing-queue")|{instance:.labels.instance,health,lastError})' <<< "$targets"
(( count >= 2 )) || { echo "Fewer than two healthy targets" >&2; exit 1; }
echo "PROMETHEUS VERIFIED: $count healthy printing-queue scrape targets"

rules=$(curl -fsS "$prom/api/v1/rules")
jq '.data.groups[].rules[] | select(.type=="alerting") | {name,state,health}' <<<"$rules"
jq -e '[.data.groups[].rules[] | select(.type=="alerting") | .name] | sort == ["PrintingQueueDatabaseUnavailable","PrintingQueueHighErrorRate","PrintingQueueHighP95Latency","PrintingQueueReplicaUnavailable","PrintingQueueResourceExporterUnavailable"]' <<< "$rules" >/dev/null

# Verify dashboard over the localhost port-forward without displaying credentials.
password=$("${K[@]}" -n "$NS" get secret grafana-admin -o jsonpath='{.data.password}' | base64 -d)
printf 'user = "admin:%s"\n' "$password" > "$tmp/grafana-auth.conf"
unset password
curl -fsS "$grafana/api/health" | jq '{database,version}'
curl -fsS --config "$tmp/grafana-auth.conf" "$grafana/api/datasources/uid/prometheus" | jq '{uid,type,url}'
dashboard=$(curl -fsS --config "$tmp/grafana-auth.conf" "$grafana/api/dashboards/uid/printing-queue-prod")
jq '{title:.dashboard.title,uid:.dashboard.uid,panels:[.dashboard.panels[].title]}' <<<"$dashboard"
jq -e '.dashboard.uid=="printing-queue-prod" and (.dashboard.panels|length)>=12' <<< "$dashboard" >/dev/null
echo "GRAFANA VERIFIED: provisioned Prometheus datasource and twelve dashboard panels."
# Query shared DB gauge without summing duplicate values from multiple replicas.
curl -fsS --get --data-urlencode 'query=max(print_jobs_total{job="printing-queue"})' "$prom/api/v1/query" | jq '.data.result'
for metric in css4003_kubernetes_metrics_up css4003_mysql_up; do
  for attempt in {1..12}; do
    result=$(curl -fsS --get --data-urlencode "query=$metric" "$prom/api/v1/query")
    if jq -e 'any(.data.result[]?; .value[1]=="1")' <<<"$result" >/dev/null; then break; fi
    sleep 5
  done
  jq -e 'any(.data.result[]?; .value[1]=="1")' <<<"$result" >/dev/null
  jq -c '.data.result' <<<"$result"
done
nodes=$(curl -fsS --get --data-urlencode 'query=css4003_node_cpu_cores' "$prom/api/v1/query")
jq -e '.data.result|length>=2' <<<"$nodes" >/dev/null
jq '.data.result' <<<"$nodes"
echo "RESOURCE EXPORTER VERIFIED: direct MySQL + two node metrics + pod statuses"
echo "MONITORING VERIFICATION PASSED"

