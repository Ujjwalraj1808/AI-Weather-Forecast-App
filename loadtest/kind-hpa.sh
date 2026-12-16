#!/usr/bin/env bash
# Deploys the app to a local kind cluster with metrics-server, runs the k6 test
# against the Service and prints the HPA every 15 seconds. From the repository root:
#   bash loadtest/kind-hpa.sh
# Delete the cluster afterwards with: kind delete cluster --name weather-load
set -euo pipefail
export MSYS_NO_PATHCONV=1
CLUSTER=weather-load
NS=weather
K="kubectl --context kind-$CLUSTER"
METRICS=https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.8.0/components.yaml

docker build -q -t weather-app:e2e .
kind get clusters | grep -qx "$CLUSTER" || kind create cluster --name "$CLUSTER" --wait 180s
kind load docker-image weather-app:e2e --name "$CLUSTER"

$K apply -f "$METRICS"
# kind's kubelet certificate is self-signed; this flag is for local clusters only.
$K -n kube-system get deploy metrics-server -o yaml | grep -q kubelet-insecure-tls ||
  $K -n kube-system patch deploy metrics-server --type=json \
    -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
$K -n kube-system rollout status deploy/metrics-server --timeout=180s

$K create namespace $NS --dry-run=client -o yaml | $K apply -f -
$K -n $NS create configmap loadtest --from-file=loadtest/fake_weather.py --from-file=loadtest/predict.js \
  --dry-run=client -o yaml | $K apply -f -
$K -n $NS create secret generic weather-app-secrets --from-literal=WEATHER_API_KEY=fake-key-for-load-test \
  --dry-run=client -o yaml | $K apply -f -

$K -n $NS apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: fake-weather, labels: {app: fake-weather}}
spec:
  containers:
    - name: fake
      image: python:3.12-slim
      command: ["python", "-u", "/scripts/fake_weather.py"]
      volumeMounts: [{name: scripts, mountPath: /scripts}]
  volumes: [{name: scripts, configMap: {name: loadtest}}]
---
apiVersion: v1
kind: Service
metadata: {name: fake-weather}
spec:
  selector: {app: fake-weather}
  ports: [{port: 8081}]
YAML

helm upgrade --install weather-app deploy/k8s/weather-app --kube-context kind-$CLUSTER -n $NS \
  --set image.repository=weather-app --set image.tag=e2e --set image.pullPolicy=Never \
  --set-string config.RATE_LIMIT_PER_MINUTE=1000000 \
  --set-string config.WEATHER_API_BASE_URL=http://fake-weather:8081
$K -n $NS rollout status deploy/weather-app --timeout=180s
$K -n $NS wait pod/fake-weather --for=condition=Ready --timeout=180s

# Wait until the HPA can read CPU.
for _ in $(seq 1 40); do
  $K -n $NS get hpa weather-app -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' | grep -q . && break
  sleep 5
done

$K -n $NS delete pod k6 --ignore-not-found
# No connection reuse: otherwise k6 stays on the first pod and new pods get no traffic.
$K -n $NS apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: k6}
spec:
  restartPolicy: Never
  containers:
    - name: k6
      image: grafana/k6:1.3.0
      args: ["run", "/scripts/predict.js"]
      env:
        - {name: TARGET, value: "http://weather-app"}
        - {name: K6_NO_CONNECTION_REUSE, value: "true"}
      volumeMounts: [{name: scripts, mountPath: /scripts}]
  volumes: [{name: scripts, configMap: {name: loadtest}}]
YAML

start=$(date +%s)
while :; do
  sleep 15
  phase=$($K -n $NS get pod k6 -o jsonpath='{.status.phase}')
  echo "t=$(($(date +%s) - start))s k6=$phase $($K -n $NS get hpa weather-app --no-headers)"
  [[ $phase == Succeeded || $phase == Failed || $(($(date +%s) - start)) -gt 420 ]] && break
done
$K -n $NS logs k6 | grep -E "http_req|checks|p\(95\)|status is" || true
$K -n $NS get pods
