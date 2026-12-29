#!/usr/bin/env bash
set -euo pipefail

# Run against a disposable cluster with the COSI controller and driver installed.
: "${COSI_NAMESPACE:?Set COSI_NAMESPACE to the test namespace}"
: "${COSI_RGW_SECRET:?Set COSI_RGW_SECRET to the provisioning Secret name}"
: "${COSI_RGW_NAMESPACE:?Set COSI_RGW_NAMESPACE to the provisioning Secret namespace}"
driver="${COSI_DRIVER_NAME:-cosi.ceph.objectstorage.k8s.io}"
name="cosi-smoke-$(date +%s)-$RANDOM"
namespace="$COSI_NAMESPACE"

cleanup() {
    local status="$1"
    local cleanup_failed=0
    kubectl -n "$namespace" delete bucketaccess "$name" --ignore-not-found --timeout=120s || cleanup_failed=1
    kubectl -n "$namespace" delete bucketclaim "$name" --ignore-not-found --timeout=120s || cleanup_failed=1
    kubectl delete bucketaccessclass "$name" --ignore-not-found || cleanup_failed=1
    kubectl delete bucketclass "$name" --ignore-not-found || cleanup_failed=1
    kubectl -n "$namespace" delete pod "$name" --ignore-not-found --timeout=60s || cleanup_failed=1
    if (( cleanup_failed )); then
        echo "COSI smoke test cleanup failed" >&2
        if (( status == 0 )); then
            status=1
        fi
    fi
    exit "$status"
}
trap 'cleanup "$?"' EXIT

cat <<MANIFEST | kubectl apply -f -
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketClass
metadata:
  name: $name
driverName: $driver
deletionPolicy: Delete
parameters:
  objectStoreUserSecretName: $COSI_RGW_SECRET
  objectStoreUserSecretNamespace: $COSI_RGW_NAMESPACE
---
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketClaim
metadata:
  name: $name
  namespace: $namespace
spec:
  bucketClassName: $name
  protocols:
    - S3
---
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketAccessClass
metadata:
  name: $name
driverName: $driver
authenticationType: Key
parameters:
  objectStoreUserSecretName: $COSI_RGW_SECRET
  objectStoreUserSecretNamespace: $COSI_RGW_NAMESPACE
---
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketAccess
metadata:
  name: $name
  namespace: $namespace
spec:
  bucketClaimName: $name
  bucketAccessClassName: $name
  credentialsSecretName: $name
  protocol: S3
MANIFEST

for attempt in $(seq 1 120); do
    if kubectl -n "$namespace" get secret "$name" >/dev/null 2>&1; then
        break
    fi
    sleep 5
done
kubectl -n "$namespace" get secret "$name" >/dev/null

# Execute inside the cluster so the RGW service endpoint is reachable.
cat <<MANIFEST | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: $name
  namespace: $namespace
spec:
  restartPolicy: Never
  containers:
    - name: smoke
      image: python:3.12-slim
      command: ["sh", "-ec"]
      args:
        - |
          pip install --disable-pip-version-check --quiet boto3
          python - <<'PY'
          import json
          import boto3
          from botocore.config import Config
          with open("/credentials/BucketInfo") as f:
              spec = json.load(f)["spec"]
          credentials = spec["secretS3"]
          client = boto3.client("s3",
              endpoint_url=credentials["endpoint"],
              aws_access_key_id=credentials["accessKeyID"],
              aws_secret_access_key=credentials["accessSecretKey"],
              region_name=credentials.get("region") or "us-east-1",
              config=Config(s3={"addressing_style": "path"}))
          bucket = spec["bucketName"]
          key = "smoke"
          payload = b"ceph cosi smoke test"
          client.put_object(Bucket=bucket, Key=key, Body=payload)
          try:
              assert client.get_object(Bucket=bucket, Key=key)["Body"].read() == payload
          finally:
              client.delete_object(Bucket=bucket, Key=key)
          PY
      volumeMounts:
        - name: credentials
          mountPath: /credentials
          readOnly: true
  volumes:
    - name: credentials
      secret:
        secretName: $name
MANIFEST
if ! kubectl -n "$namespace" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$name" --timeout=300s; then
    kubectl -n "$namespace" logs "$name" || true
    exit 1
fi
