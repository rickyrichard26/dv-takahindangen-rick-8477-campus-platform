#!/usr/bin/env bash
# Prove that new structured request logs from each ready replica reach Loki.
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
"${K[@]}" -n "$NS" port-forward --address 127.0.0.1 svc/loki 13100:3100 >"$tmp/loki.log" 2>&1 &
pids+=("$!")
"${K[@]}" -n "$NS" port-forward --address 127.0.0.1 svc/grafana 13000:3000 >"$tmp/grafana.log" 2>&1 &
pids+=("$!")
loki=http://127.0.0.1:13100
grafana=http://127.0.0.1:13000
for endpoint in "$loki/ready" "$grafana/api/health"; do
  ready=0
  for attempt in {1..20}; do
    if curl -fsS --max-time 3 "$endpoint" >/dev/null 2>&1; then ready=1; break; fi
    sleep 2
  done
  (( ready )) || { echo "Endpoint not ready: $endpoint" >&2; cat "$tmp/loki.log" "$tmp/grafana.log" >&2; exit 1; }
done

mapfile -t pods < <("${K[@]}" -n printing-queue get pods -l app.kubernetes.io/name=app -o json |
  jq -r '.items[] | select(.metadata.deletionTimestamp==null and .status.phase=="Running" and any(.status.containerStatuses[]?; .name=="app" and .ready==true)) | .metadata.name')
(( ${#pods[@]}>=2 )) || { echo "Expected two ready app pods" >&2; exit 1; }

# Generate a harmless read-only request on each replica with a unique request ID.
for pod in "${pods[@]}"; do
  marker="css4003-loki-$(date -u +%s)-$RANDOM"
  "${K[@]}" -n printing-queue exec "$pod" -- python -c '
import urllib.request,sys
request=urllib.request.Request("http://127.0.0.1:8000/info",headers={"X-Request-ID":sys.argv[1]})
with urllib.request.urlopen(request,timeout=10) as r:
    assert r.status==200 and r.headers.get("x-request-id")==sys.argv[1]
print("Generated request ID:",sys.argv[1])
' "$marker"
  query="{namespace=\"printing-queue\",app=\"app\",pod=\"$pod\"} |= \"$marker\" | json | request_id=\"$marker\""
  start=$(date -u -d '5 minutes ago' +%s%N)
  found=0
  for attempt in {1..24}; do
    if result=$(curl -fsS --max-time 10 --get "$loki/loki/api/v1/query_range" \
       --data-urlencode "query=$query" --data-urlencode "start=$start" \
       --data-urlencode 'limit=20'); then
      if jq -e --arg marker "$marker" '[.data.result[].values[]?[1]|fromjson|select(.request_id==$marker and .status==200)]|length>0' <<< "$result" >/dev/null; then
        found=1
        jq --arg marker "$marker" '[.data.result[] | .stream as $labels | .values[]?[1] | fromjson | select(.request_id==$marker) | {pod:$labels.pod,node:$labels.node,request_id,method,path,status,duration_ms}]' <<< "$result"
        break
      fi
    fi
    sleep 5
  done
  if (( ! found )); then
    echo "Could not find log for $pod request $marker" >&2
    "${K[@]}" -n "$NS" logs deployment/alloy --tail=50 >&2 || true
    exit 1
  fi
done

# Verify datasource exists without exposing the admin credential.
password=$("${K[@]}" -n "$NS" get secret grafana-admin -o jsonpath='{.data.password}' | base64 -d)
printf 'user = "admin:%s"\n' "$password" > "$tmp/grafana-auth.conf"
unset password
curl -fsS --config "$tmp/grafana-auth.conf" "$grafana/api/datasources/uid/loki" | jq '{uid,type,url}'
health=$(curl -fsS --config "$tmp/grafana-auth.conf" "$grafana/api/datasources/uid/loki/health")
jq '{status,message}' <<< "$health"
jq -e '(.status|ascii_downcase)=="ok"' <<< "$health" >/dev/null
curl -fsS --config "$tmp/grafana-auth.conf" "$grafana/api/dashboards/uid/printing-queue-logs" | jq -e '{uid:.dashboard.uid,title:.dashboard.title,panels:[.dashboard.panels[].title]} | select(.uid=="printing-queue-logs")'
echo "LOGGING VERIFICATION PASSED: structured request logs from ${#pods[@]} replicas in Loki."
