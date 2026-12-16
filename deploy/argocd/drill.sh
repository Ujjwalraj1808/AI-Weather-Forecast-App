#!/usr/bin/env bash
# GitOps drill on a throwaway kind cluster. A git server inside the cluster stands in
# for GitHub, so the drill can push good and bad commits without touching this repository:
#   first sync -> change in git -> manual drift -> broken release -> git revert
# From the repository root:  bash deploy/argocd/drill.sh
# Clean up with:             kind delete cluster --name weather-gitops
set -euo pipefail
export MSYS_NO_PATHCONV=1
CLUSTER=weather-gitops
ARGOCD=v3.6.7
K="kubectl --context kind-$CLUSTER"

# wait_for "description" "command" "expected output"; prints how long it took.
wait_for() {
  local start=$SECONDS
  until [[ "$(eval "$2" 2>/dev/null || true)" == "$3" ]]; do
    if ((SECONDS - start > 420)); then
      echo "TIMEOUT: $1" >&2
      $K get pods -A >&2
      $K -n argocd get application weather-app -o jsonpath='{.status.conditions}' >&2 || true
      exit 1
    fi
    sleep 3
  done
  echo "$1: $((SECONDS - start))s"
}
deploy() { $K -n weather get deploy weather-app -o jsonpath="$1"; }
health() { $K -n default exec gitserver -- wget -qO- -T 5 http://weather-app.weather/health; }
in_repo() { $K -n default exec gitserver -- sh -c "cd /work && $1"; }

docker build -q -t weather-app:e2e .
kind get clusters | grep -qx "$CLUSTER" || kind create cluster --name "$CLUSTER" --wait 180s
kind load docker-image weather-app:e2e --name "$CLUSTER"

$K create namespace argocd --dry-run=client -o yaml | $K apply -f -
$K apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD/manifests/core-install.yaml" >/dev/null
# Poll git every 30s (the default is a few minutes) so the drill is quick to watch.
$K -n argocd patch configmap argocd-cm --type merge \
  -p '{"data":{"timeout.reconciliation":"30s","timeout.reconciliation.jitter":"0s"}}'
$K -n argocd rollout restart statefulset/argocd-application-controller deployment/argocd-repo-server
$K -n argocd rollout status deployment/argocd-repo-server --timeout=420s
$K -n argocd rollout status statefulset/argocd-application-controller --timeout=420s
# core-install has no API server, which is what normally creates the default project.
$K apply -n argocd -f - <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata: {name: default}
spec:
  sourceRepos: ["*"]
  destinations: [{server: "*", namespace: "*"}]
  clusterResourceWhitelist: [{group: "*", kind: "*"}]
YAML

# Start clean, so the drill can be run again on the same cluster.
$K -n argocd delete application weather-app --ignore-not-found
$K delete namespace weather --ignore-not-found
$K -n default delete pod gitserver --ignore-not-found

$K -n default apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: gitserver, labels: {app: gitserver}}
spec:
  containers:
    - name: git
      image: alpine:3.22
      command: ["sh", "-c"]
      args:
        - apk add --no-cache git git-daemon >/dev/null &&
          git init -q --bare -b main /srv/repo.git &&
          exec git daemon --reuseaddr --export-all --base-path=/srv /srv
      readinessProbe: {tcpSocket: {port: 9418}, periodSeconds: 3}
---
apiVersion: v1
kind: Service
metadata: {name: gitserver}
spec:
  selector: {app: gitserver}
  ports: [{port: 9418}]
YAML
$K -n default wait pod/gitserver --for=condition=Ready --timeout=300s
$K -n default exec gitserver -- sh -c 'git clone -q /srv/repo.git /work && mkdir -p /work/deploy/k8s'
$K -n default cp deploy/k8s/weather-app gitserver:/work/deploy/k8s/weather-app
in_repo 'git config user.email drill@example.invalid && git config user.name drill &&
  sed -i "s/tag: latest/tag: e2e/" deploy/k8s/weather-app/values.yaml &&
  git add -A && git commit -qm "Chart" && git push -q origin HEAD:main'

# Same Application as application.yaml, pointed at the in-cluster git server and the local image.
$K apply -n argocd -f - <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: weather-app}
spec:
  project: default
  source:
    repoURL: git://gitserver.default.svc.cluster.local/repo.git
    targetRevision: main
    path: deploy/k8s/weather-app
    helm:
      releaseName: weather-app
      parameters:
        - {name: image.repository, value: weather-app}
        - {name: image.pullPolicy, value: Never}
        - {name: autoscaling.enabled, value: "false"}
  destination: {server: "https://kubernetes.default.svc", namespace: weather}
  syncPolicy:
    automated: {prune: true, selfHeal: true}
    syncOptions: [CreateNamespace=true]
YAML

echo "=== 1. First sync"
wait_for "Synced and Healthy" \
  "$K -n argocd get application weather-app -o jsonpath='{.status.sync.status} {.status.health.status}'" "Synced Healthy"

echo "=== 2. Change in git: replicaCount 1 -> 2"
in_repo 'sed -i "s/replicaCount: 1/replicaCount: 2/" deploy/k8s/weather-app/values.yaml &&
  git commit -qam "Two replicas" && git push -q origin HEAD:main'
wait_for "2 pods ready after git push" "deploy '{.status.readyReplicas}'" "2"

echo "=== 3. Manual drift: kubectl scale to 4"
$K -n weather scale deploy weather-app --replicas=4
wait_for "Argo CD put it back to 2" "deploy '{.spec.replicas}'" "2"

echo "=== 4. Broken release: an image tag that does not exist"
in_repo 'sed -i "s/tag: e2e/tag: broken/" deploy/k8s/weather-app/values.yaml &&
  git commit -qam "Release broken image" && git push -q origin HEAD:main'
wait_for "new pod stuck" \
  "$K -n weather get pods -o jsonpath='{.items[*].status.containerStatuses[*].state.waiting.reason}'" "ErrImageNeverPull"
echo "ready pods during the bad release: $(deploy '{.status.readyReplicas}'), /health: $(health)"
echo "Argo CD: $($K -n argocd get application weather-app -o jsonpath='{.status.sync.status} {.status.health.status}')"

echo "=== 5. Roll back with git revert"
in_repo 'git revert --no-edit HEAD >/dev/null && git push -q origin HEAD:main'
wait_for "back to the good image, Healthy" \
  "$K -n argocd get application weather-app -o jsonpath='{.status.sync.status} {.status.health.status}'; echo \" \$(deploy '{.spec.template.spec.containers[0].image}')\"" \
  "Synced Healthy weather-app:e2e"
echo "/health: $(health)"
in_repo 'git log --oneline'
$K -n weather get pods
