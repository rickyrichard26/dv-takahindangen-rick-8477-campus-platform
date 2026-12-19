#!/usr/bin/env bash
# Activate private S3 attachments on the existing two-replica CSS4003 application.
# A successful run creates one new demo print job and a small test object.
set -euo pipefail
if [[ $# -ne 1 || "$1" != --apply-and-test ]]; then
  echo "Usage: s3-attachment-cutover.sh --apply-and-test" >&2
  exit 2
fi
PREFIX=dv-takahindangen-rick-8477
REGION=us-east-1
NS=printing-queue
K=(k3s kubectl)
ACCOUNT=$(aws sts get-caller-identity --region "$REGION" --query Account --output text)
[[ "$ACCOUNT" =~ ^[0-9]{12}$ ]]
BUCKET="$PREFIX-files-$ACCOUNT"

"${K[@]}" get node "${PREFIX}-server" >/dev/null
"${K[@]}" get node "${PREFIX}-agent" >/dev/null
aws s3api head-bucket --region "$REGION" --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT"

ready_pods() {
  "${K[@]}" -n "$NS" get pods -l app.kubernetes.io/name=app -o json |
    jq -r '.items[] | select(.metadata.deletionTimestamp == null and .status.phase == "Running" and any(.status.containerStatuses[]?; .name == "app" and .ready == true)) | .metadata.name'
}

mapfile -t pods < <(ready_pods)
if (( ${#pods[@]} < 2 )); then
  echo "Refusing migration: at least two ready app pods are required" >&2
  exit 1
fi

for pod in "${pods[@]}"; do
  "${K[@]}" -n "$NS" exec "$pod" -- python -c '
import boto3, sys
from botocore.config import Config
boto3.client("s3", region_name="us-east-1", config=Config(connect_timeout=5, read_timeout=5, retries={"max_attempts": 2})).head_bucket(Bucket=sys.argv[1], ExpectedBucketOwner=sys.argv[2])
print("S3 access verified from app pod")
' "$BUCKET" "$ACCOUNT"
done

backend=$("${K[@]}" -n "$NS" get configmap app-config -o jsonpath='{.data.STORAGE_BACKEND}')
active_bucket=$("${K[@]}" -n "$NS" get configmap app-config -o jsonpath='{.data.BUCKET}')
if [[ "$backend" == local && "$active_bucket" == /app/data/uploads ]]; then
  references=$("${K[@]}" -n "$NS" exec mysql-0 -- /bin/bash -c '
    export MYSQL_PWD="$(cat /run/secrets/db/root_password)"
    exec mysql -uroot campus -Nse "SELECT COUNT(*) FROM print_jobs WHERE attachment_key IS NOT NULL AND LENGTH(attachment_key)>0"
  ')
  [[ "$references" == 0 ]] || { echo "Existing attachment references require migration first." >&2; exit 1; }
  for pod in "${pods[@]}"; do
    count=$("${K[@]}" -n "$NS" exec "$pod" -- /bin/sh -c 'find /app/data/uploads -type f | wc -l')
    [[ "${count//[[:space:]]/}" == 0 ]] || { echo "Local files require migration first." >&2; exit 1; }
  done

  # Only the app ConfigMap changes. The production MySQL StatefulSet,
  # backup CronJob, PVC and database credentials are untouched.
  patch=$(jq -n --arg bucket "$BUCKET" '{data:{STORAGE_BACKEND:"s3",BUCKET:$bucket,AWS_DEFAULT_REGION:"us-east-1"}}')
  "${K[@]}" -n "$NS" patch configmap app-config --type merge --patch "$patch"
  "${K[@]}" -n "$NS" rollout restart deployment/app
elif [[ "$backend" == s3 && "$active_bucket" == "$BUCKET" ]]; then
  echo "Expected S3 ConfigMap already configured."
else
  echo "Refusing unexpected application storage configuration" >&2
  exit 1
fi
"${K[@]}" -n "$NS" rollout status deployment/app --timeout=180s
mapfile -t pods < <(ready_pods)
(( ${#pods[@]} >= 2 )) || { echo "Expected at least two ready replicas" >&2; exit 1; }

for pod in "${pods[@]}"; do
  echo "Verifying replica: $pod"
  "${K[@]}" -n "$NS" exec "$pod" -- python -c '
import json, urllib.request
base="http://127.0.0.1:8000"
with urllib.request.urlopen(base+"/info", timeout=10) as r:
    info=json.load(r)
with urllib.request.urlopen(base+"/readyz", timeout=10) as r:
    ready=json.load(r)
assert info["storage_backend"]=="s3" and ready["ready"] is True
print(json.dumps({"hostname":info["hostname"],"storage_backend":info["storage_backend"],"ready":ready["ready"]}))
'
done

# Upload from pod 1, then retrieve the exact bytes through pod 2.
result=$("${K[@]}" -n "$NS" exec -i "${pods[0]}" -- python - <<'PY'
import hashlib, json, sys, urllib.request, uuid
base="http://127.0.0.1:8000"
payload=b"CSS4003 shared S3 attachment verification\n"
request=urllib.request.Request(base+"/api/jobs", method="POST",
    data=json.dumps({"title":"CSS4003 S3 verification","description":"Cross-replica storage test","pages":1,"status":"queued"}).encode(),
    headers={"Content-Type":"application/json"})
with urllib.request.urlopen(request,timeout=15) as r:
    assert r.status==201
    job=json.load(r)
job_id=job["id"]
print(f"Created demonstration print job {job_id}",file=sys.stderr)
boundary="css4003-"+uuid.uuid4().hex
body=(f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"verification.txt\"\r\nContent-Type: text/plain\r\n\r\n".encode()
      +payload+f"\r\n--{boundary}--\r\n".encode())
request=urllib.request.Request(f"{base}/api/jobs/{job_id}/attachment",method="POST",data=body,
    headers={"Content-Type":f"multipart/form-data; boundary={boundary}"})
with urllib.request.urlopen(request,timeout=30) as r:
    attached=json.load(r)
assert attached["attachment_name"]=="verification.txt"
print(json.dumps({"job_id":job_id,"sha256":hashlib.sha256(payload).hexdigest(),"bytes":len(payload)}))
PY
)
job_id=$(jq -er '.job_id|numbers' <<<"$result")
expected=$(jq -er '.sha256' <<<"$result")
bytes=$(jq -er '.bytes|numbers' <<<"$result")
echo "UPLOAD VERIFIED: ${pods[0]}, job=$job_id, bytes=$bytes, sha256=$expected"

"${K[@]}" -n "$NS" exec -i "${pods[1]}" -- python - "$job_id" "$expected" <<'PY'
import hashlib, sys, urllib.request
with urllib.request.urlopen(f"http://127.0.0.1:8000/api/jobs/{sys.argv[1]}/attachment",timeout=30) as r:
    data=r.read()
actual=hashlib.sha256(data).hexdigest()
assert actual==sys.argv[2], "download bytes differ from upload"
print("DOWNLOAD VERIFIED: sha256="+actual)
PY
echo "Downloaded through distinct replica: ${pods[1]}"

objects=$(aws s3api list-objects-v2 --region "$REGION" --bucket "$BUCKET" \
  --expected-bucket-owner "$ACCOUNT" --prefix "jobs/$job_id/" --query 'Contents[].Key' --output json)
key=$(jq -er 'select(length==1)|.[0]' <<<"$objects")
metadata=$(aws s3api head-object --region "$REGION" --bucket "$BUCKET" --key "$key" \
  --expected-bucket-owner "$ACCOUNT" --query '{bytes:ContentLength,encryption:ServerSideEncryption,type:ContentType}' --output json)
jq -e --argjson bytes "$bytes" '.bytes==$bytes and .encryption=="AES256"' <<<"$metadata" >/dev/null
echo "S3 OBJECT VERIFIED: $key"
echo "$metadata"
echo "S3 CUTOVER AND CROSS-REPLICA TEST PASSED. Demo record and tiny object retained as evidence."
