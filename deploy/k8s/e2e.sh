#!/usr/bin/env bash
# End-to-end deploy test, used by CI and runnable locally:
#   kind cluster -> load the image -> Secret from an env file -> helm install
#   -> wait for the rollout -> curl /health through the Service from inside the cluster.
#
# Usage (from the repository root):
#   docker build -t weather-app:e2e .
#   bash deploy/k8s/e2e.sh                 # uses .env if it exists, else .env.example
#   KEEP_CLUSTER=1 bash deploy/k8s/e2e.sh  # leave the cluster running to explore it
set -euo pipefail

CLUSTER="${CLUSTER:-weather-e2e}"
IMAGE="${IMAGE:-weather-app:e2e}"
RELEASE="${RELEASE:-weather-app}"
NAMESPACE="${NAMESPACE:-weather}"
SECRET_NAME="weather-app-secrets"
CURL_IMAGE="curlimages/curl:8.17.0"
CHART_DIR="$(cd "$(dirname "$0")" && pwd)/weather-app"

if [[ -z "${ENV_FILE:-}" ]]; then
  if [[ -f .env ]]; then ENV_FILE=.env; else ENV_FILE=.env.example; fi
fi

diagnostics() {
  echo "::group::Diagnostics"
  kubectl -n "$NAMESPACE" get all,hpa,configmap -o wide || true
  kubectl -n "$NAMESPACE" describe pods -l "app.kubernetes.io/instance=$RELEASE" || true
  kubectl -n "$NAMESPACE" logs -l "app.kubernetes.io/instance=$RELEASE" --tail=100 || true
  echo "::endgroup::"
}
cleanup() {
  if [[ -z "${KEEP_CLUSTER:-}" && -n "${CREATED_CLUSTER:-}" ]]; then
    kind delete cluster --name "$CLUSTER"
  fi
}
trap diagnostics ERR
trap cleanup EXIT

if ! grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)"; then
  kind create cluster --name "$CLUSTER" --wait 120s
  CREATED_CLUSTER=1
fi
kubectl config use-context "kind-$CLUSTER"

echo "--> Loading $IMAGE into kind"
kind load docker-image "$IMAGE" --name "$CLUSTER"

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# The Secret is built from a local env file at deploy time; it is never written to the repository.
echo "--> Creating Secret $SECRET_NAME from $ENV_FILE"
kubectl -n "$NAMESPACE" create secret generic "$SECRET_NAME" \
  --from-env-file="$ENV_FILE" --dry-run=client -o yaml | kubectl apply -f -

echo "--> helm upgrade --install"
helm upgrade --install "$RELEASE" "$CHART_DIR" \
  --namespace "$NAMESPACE" \
  --set image.repository="${IMAGE%:*}" \
  --set image.tag="${IMAGE##*:}" \
  --set image.pullPolicy=Never

start=$(date +%s)
kubectl -n "$NAMESPACE" rollout status "deployment/$RELEASE" --timeout=180s
echo "--> Rollout finished in $(( $(date +%s) - start ))s"

kubectl -n "$NAMESPACE" get deploy,pods,svc,hpa

echo "--> GET /health through the Service"
# Run curl as a one-off pod and read its logs once it has finished
# (attaching with `kubectl run -i` can miss or duplicate output when the pod exits quickly).
CURL_POD="e2e-curl-$$"
kubectl -n "$NAMESPACE" run "$CURL_POD" --image="$CURL_IMAGE" --restart=Never \
  --command -- curl -fsS --retry 10 --retry-delay 2 --retry-all-errors \
  "http://$RELEASE.$NAMESPACE.svc.cluster.local/health"
kubectl -n "$NAMESPACE" wait "pod/$CURL_POD" --for=jsonpath='{.status.phase}'=Succeeded --timeout=90s
body=$(kubectl -n "$NAMESPACE" logs "$CURL_POD")
kubectl -n "$NAMESPACE" delete pod "$CURL_POD" --wait=false
echo "$body"
if [[ "$body" != '{"status":"ok"}' ]]; then
  echo "Unexpected /health response" >&2
  exit 1
fi
echo "--> E2E passed"
