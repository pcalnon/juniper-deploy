#!/usr/bin/env bash
#####################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     scripts/test_k8s.sh
# Author:        Paul Calnon
#
# Description:
#    Integration test harness for the Juniper Helm chart.
#    Creates a local Kubernetes cluster (kind or minikube), builds
#    container images, installs the chart, validates health endpoints,
#    checks that every service logs to stdout from a read-only root
#    (LR-C2 of juniper-ml's logging requirements), checks that a pod
#    outside the release cannot reach juniper-cascor, juniper-canopy or
#    Redis while `kubectl port-forward` can open the dashboard (SEC-F22),
#    checks that Redis takes only TLS and its password, from canopy's pod,
#    checks that a dashboard sign-in outlives a restart of canopy,
#    runs helm tests, and tears down.
#
# Usage:
#    bash scripts/test_k8s.sh                 # Auto-detect kind or minikube
#    bash scripts/test_k8s.sh --driver kind   # Force kind
#    bash scripts/test_k8s.sh --driver minikube
#    bash scripts/test_k8s.sh --published     # Build nothing: run the chart's pinned images
#    bash scripts/test_k8s.sh --no-teardown   # Keep cluster after test
#
# Prerequisites:
#    - Docker
#    - kind (https://kind.sigs.k8s.io/) or minikube
#    - helm >= 3.0
#    - kubectl
#####################################################################

set -euo pipefail

# ── Configuration ──────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CHART_DIR="$REPO_DIR/k8s/helm/juniper"
CLUSTER_NAME="${JUNIPER_K8S_TEST_CLUSTER:-juniper-test}"
NAMESPACE="${JUNIPER_K8S_TEST_NAMESPACE:-juniper}"
RELEASE_NAME="${JUNIPER_K8S_TEST_RELEASE:-juniper}"
TIMEOUT="${JUNIPER_K8S_TEST_TIMEOUT:-300}"  # seconds
DRIVER=""
TEARDOWN=true
PUBLISHED=false

# ── Argument parsing ──────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
    case $1 in
        --driver)
            DRIVER="$2"
            shift 2
            ;;
        --no-teardown)
            TEARDOWN=false
            shift
            ;;
        --published)
            PUBLISHED=true
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [--driver kind|minikube] [--published] [--no-teardown]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

# ── Utilities ─────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

step_count=0
step() {
    step_count=$((step_count + 1))
    echo ""
    echo -e "${GREEN}━━━ Step $step_count: $* ━━━${NC}"
}

check_command() {
    if ! command -v "$1" &>/dev/null; then
        log_error "$1 is required but not found in PATH"
        return 1
    fi
}

cleanup() {
    if [[ "$TEARDOWN" == "true" ]]; then
        log_info "Cleaning up..."
        helm uninstall "$RELEASE_NAME" --namespace "$NAMESPACE" 2>/dev/null || true
        kubectl delete namespace "$NAMESPACE" --wait=false 2>/dev/null || true

        if [[ "$DRIVER" == "kind" ]]; then
            kind delete cluster --name "$CLUSTER_NAME" 2>/dev/null || true
        elif [[ "$DRIVER" == "minikube" ]]; then
            minikube delete --profile "$CLUSTER_NAME" 2>/dev/null || true
        fi
    else
        log_warn "Skipping teardown (--no-teardown). Cluster '$CLUSTER_NAME' is still running."
        log_warn "  helm uninstall $RELEASE_NAME -n $NAMESPACE"
        if [[ "$DRIVER" == "kind" ]]; then
            log_warn "  kind delete cluster --name $CLUSTER_NAME"
        else
            log_warn "  minikube delete --profile $CLUSTER_NAME"
        fi
    fi
}

# ── Preflight ─────────────────────────────────────────────────────
step "Preflight checks"

check_command docker
check_command helm
check_command kubectl

# Auto-detect driver
if [[ -z "$DRIVER" ]]; then
    if command -v kind &>/dev/null; then
        DRIVER="kind"
    elif command -v minikube &>/dev/null; then
        DRIVER="minikube"
    else
        log_error "Neither 'kind' nor 'minikube' found. Install one of them."
        exit 1
    fi
fi
check_command "$DRIVER"

log_info "Driver: $DRIVER"
log_info "Cluster: $CLUSTER_NAME"
log_info "Namespace: $NAMESPACE"
log_info "Chart: $CHART_DIR"

if [[ ! -f "$CHART_DIR/Chart.yaml" ]]; then
    log_error "Chart.yaml not found at $CHART_DIR"
    exit 1
fi

trap cleanup EXIT

# ── Step: Create cluster ──────────────────────────────────────────
step "Create local Kubernetes cluster"

if [[ "$DRIVER" == "kind" ]]; then
    if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
        log_info "Cluster '$CLUSTER_NAME' already exists, reusing."
    else
        kind create cluster --name "$CLUSTER_NAME" --wait 60s
    fi
elif [[ "$DRIVER" == "minikube" ]]; then
    if minikube status --profile "$CLUSTER_NAME" &>/dev/null; then
        log_info "Cluster '$CLUSTER_NAME' already running, reusing."
    else
        minikube start --profile "$CLUSTER_NAME" --wait=all
    fi
fi

kubectl cluster-info
log_info "Cluster is ready."

# ── Step: Build and load images ───────────────────────────────────
IMAGE_ARGS=()
if [[ "$PUBLISHED" == "true" ]]; then
    log_info "--published: the cluster pulls the images values.yaml pins."
else
    step "Build container images"

    PARENT_DIR="$(cd "$REPO_DIR/.." && pwd)"

    declare -A IMAGES=(
        ["juniper-data"]="$PARENT_DIR/juniper-data"
        ["juniper-cascor"]="$PARENT_DIR/juniper-cascor"
        ["juniper-canopy"]="$PARENT_DIR/juniper-canopy"
        ["juniper-cascor-worker"]="$PARENT_DIR/juniper-cascor-worker"
    )

    for image_name in "${!IMAGES[@]}"; do
        build_context="${IMAGES[$image_name]}"
        if [[ -f "$build_context/Dockerfile" ]]; then
            log_info "Building $image_name from $build_context..."
            docker build -t "$image_name:latest" "$build_context"
        else
            log_warn "Dockerfile not found for $image_name at $build_context, skipping."
        fi
    done

    step "Load images into cluster"

    for image_name in "${!IMAGES[@]}"; do
        if docker image inspect "$image_name:latest" &>/dev/null; then
            if [[ "$DRIVER" == "kind" ]]; then
                log_info "Loading $image_name into kind..."
                kind load docker-image "$image_name:latest" --name "$CLUSTER_NAME"
            elif [[ "$DRIVER" == "minikube" ]]; then
                log_info "Loading $image_name into minikube..."
                minikube image load "$image_name:latest" --profile "$CLUSTER_NAME"
            fi
        fi
    done

    # The chart pins GHCR release tags, so point it at the images loaded above.
    for svc in data cascor canopy worker; do
        IMAGE_ARGS+=(--set "$svc.image.registry=" --set "$svc.image.tag=latest" --set "$svc.image.pullPolicy=Never")
    done
fi

# ── Step: Helm dependency build ───────────────────────────────────
step "Resolve Helm dependencies"

helm dependency build "$CHART_DIR" || {
    log_warn "Dependency build failed (may be offline). Continuing with available charts..."
}

# ── Step: Lint ────────────────────────────────────────────────────
step "Lint Helm chart"

helm lint "$CHART_DIR"
log_info "Lint passed."

# ── Step: Install ─────────────────────────────────────────────────
step "Install Helm chart"

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# The chart refuses to install without API keys (auth.requireAuth defaults to true).
# These are made per run and live only in the test cluster's Secret.
random_key() { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
DATA_KEY="$(random_key)"
CASCOR_KEY="$(random_key)"
CANOPY_KEY="$(random_key)"
REDIS_PASSWORD="$(random_key)"

# Nothing here attests what protects juniper-cascor and juniper-canopy (SEC-F22): the chart's own
# defaults have to start them.
helm install "$RELEASE_NAME" "$CHART_DIR" \
    --namespace "$NAMESPACE" \
    --set secrets.data.juniper_data_api_keys="$DATA_KEY" \
    --set secrets.data.juniper_data_api_key="$DATA_KEY" \
    --set secrets.data.juniper_cascor_api_keys="$CASCOR_KEY" \
    --set secrets.data.cascor_auth_token="$CASCOR_KEY" \
    --set secrets.data.canopy_api_key="$CANOPY_KEY" \
    --set secrets.data.redis_password="$REDIS_PASSWORD" \
    --set worker.autoscaling.enabled=false \
    --set worker.replicaCount=1 \
    "${IMAGE_ARGS[@]}" \
    --wait \
    --timeout "${TIMEOUT}s"

log_info "Helm install completed."

# The chart shortens "<release>-juniper" to the release name when that already contains "juniper".
deployment_of() {
    kubectl get deployment -n "$NAMESPACE" -o name \
        -l "app.kubernetes.io/instance=${RELEASE_NAME},app.kubernetes.io/component=$1"
}

# ── Step: Wait for pods ──────────────────────────────────────────
step "Wait for all pods to be ready"

kubectl wait --for=condition=ready pod \
    --all \
    --namespace "$NAMESPACE" \
    --timeout="${TIMEOUT}s"

log_info "All pods are ready."

kubectl get pods -n "$NAMESPACE" -o wide

# ── Step: Health checks ──────────────────────────────────────────
step "Validate service health endpoints"

FAILED=0

for svc_info in "data:8100:/v1/health" "cascor:8200:/v1/health" "canopy:8050:/v1/health"; do
    IFS=':' read -r svc port path <<< "$svc_info"
    full_svc="$(deployment_of "$svc")"

    log_info "Checking $full_svc ($path)..."

    response=$(kubectl exec "$full_svc" -n "$NAMESPACE" -- \
        python -c "
import urllib.request, json, sys
try:
    resp = urllib.request.urlopen('http://localhost:${port}${path}', timeout=10)
    data = resp.read().decode()
    print(data)
    sys.exit(0)
except Exception as e:
    print(f'FAILED: {e}', file=sys.stderr)
    sys.exit(1)
" 2>&1) || {
        log_error "Health check failed for $full_svc: $response"
        FAILED=$((FAILED + 1))
        continue
    }

    log_info "$full_svc: $response"
done

if [[ $FAILED -gt 0 ]]; then
    log_error "$FAILED health check(s) failed."
    kubectl get events -n "$NAMESPACE" --sort-by='.lastTimestamp' | tail -20
    exit 1
fi

log_info "All health checks passed."

# ── Step: Logs ───────────────────────────────────────────────────
step "Check that every service logs to stdout from a read-only root"

for svc in data cascor canopy worker; do
    deploy="$(deployment_of "$svc")"
    # The init containers carry the same context; the service is containers[0].
    read_only=$(kubectl get "$deploy" -n "$NAMESPACE" -o jsonpath='{.spec.template.spec.containers[0].securityContext.readOnlyRootFilesystem}')
    logs=$(kubectl logs "$deploy" -n "$NAMESPACE" --tail=-1 2>&1)
    records=$(grep -cE '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z' <<< "$logs" || true)
    if [[ "$read_only" != "true" ]]; then
        log_error "$svc: readOnlyRootFilesystem is '${read_only}', expected true"
        FAILED=$((FAILED + 1))
    elif [[ "$records" -eq 0 ]]; then
        log_error "$svc: kubectl logs returns no record with an ISO 8601 UTC timestamp:"
        head -n 10 <<< "$logs"
        FAILED=$((FAILED + 1))
    elif grep -iE 'read-only file system|errno 30|permission denied' <<< "$logs"; then
        log_error "$svc: a write failed (above)"
        FAILED=$((FAILED + 1))
    else
        log_info "$svc: read-only root, $records records in kubectl logs, no failed write"
    fi
done

if [[ $FAILED -gt 0 ]]; then
    log_error "$FAILED log check(s) failed."
    exit 1
fi

# ── Step: Reachability ───────────────────────────────────────────
step "Check that only port-forward reaches the control surface"

service_of() {
    kubectl get service -n "$NAMESPACE" -o jsonpath='{.items[0].metadata.name}' \
        -l "app.kubernetes.io/instance=${RELEASE_NAME},app.kubernetes.io/component=$1"
}

# The API server is the control: a probe pod that cannot reach it would prove nothing.
probe="nc -z -w 10 kubernetes.default.svc 443 && echo control=open || echo control=closed"
for target in cascor:8200 canopy:8050 redis:6379; do
    svc="${target%%:*}"
    probe+="; nc -z -w 10 $(service_of "$svc").${NAMESPACE}.svc ${target##*:} && echo $svc=open || echo $svc=closed"
done
kubectl delete pod outside-probe -n default --ignore-not-found >/dev/null
kubectl run outside-probe -n default --image=busybox:1.37 --restart=Never --command -- sh -c "$probe"
kubectl wait pod/outside-probe -n default --for=jsonpath='{.status.phase}'=Succeeded --timeout=120s
reached=$(kubectl logs outside-probe -n default)
kubectl delete pod outside-probe -n default --wait=false >/dev/null
for want in control=open cascor=closed canopy=closed redis=closed; do
    if grep -qx "$want" <<< "$reached"; then
        log_info "from a pod in another namespace: $want"
    else
        log_error "from a pod in another namespace: expected $want, got: $(tr '\n' ' ' <<< "$reached")"
        FAILED=$((FAILED + 1))
    fi
done

kubectl port-forward -n "$NAMESPACE" "service/$(service_of canopy)" 18050:8050 >/dev/null &
forward_pid=$!
if curl -fsSL --retry 10 --retry-connrefused --retry-delay 1 -H "X-API-Key: $CANOPY_KEY" -o /dev/null http://127.0.0.1:18050/dashboard/; then
    log_info "kubectl port-forward opens the dashboard"
else
    log_error "kubectl port-forward does not open the dashboard"
    FAILED=$((FAILED + 1))
fi
kill "$forward_pid" 2>/dev/null || true

if [[ $FAILED -gt 0 ]]; then
    log_error "$FAILED reachability check(s) failed."
    exit 1
fi

# ── Step: Redis ──────────────────────────────────────────────────
step "Check that juniper-canopy's pod reaches Redis over TLS with the password, and no other way"

# Python's ssl module with the address, CA and password file the chart gives canopy.
redis_probe='
import os, socket, ssl, sys
from urllib.parse import urlsplit
url = urlsplit(os.environ["REDIS_URL"])
password = open(os.environ["REDIS_PASSWORD_FILE"]).read().strip()
def ask(tls, *words):
    sock = socket.create_connection((url.hostname, url.port), timeout=10)
    if tls:
        sock = ssl.create_default_context(cafile=os.environ["REDIS_CA_FILE"]).wrap_socket(sock, server_hostname=url.hostname)
    sock.sendall(b"".join(b"*%d\r\n" % len(w) + b"".join(b"$%d\r\n%s\r\n" % (len(p), p.encode()) for p in w) for w in words))
    answer = b""
    while answer.count(b"\r\n") < len(words):
        data = sock.recv(4096)
        if not data:
            break
        answer += data
    return answer
print("scheme=" + url.scheme)
print("password=" + ("ok" if b"+PONG" in ask(True, ["AUTH", password], ["PING"]) else "refused"))
print("no-password=" + ("ok" if b"+PONG" in ask(True, ["PING"]) else "refused"))
try:
    plain = b"+PONG" in ask(False, ["AUTH", password], ["PING"])
except OSError:
    plain = False
print("plain=" + ("ok" if plain else "refused"))
'
answers=$(kubectl exec "$(deployment_of canopy)" -n "$NAMESPACE" -c juniper-canopy -- python -c "$redis_probe" 2>&1) || true
for want in scheme=rediss password=ok no-password=refused plain=refused; do
    if grep -qx "$want" <<< "$answers"; then
        log_info "Redis from juniper-canopy: $want"
    else
        log_error "Redis from juniper-canopy: expected $want, got: $answers"
        FAILED=$((FAILED + 1))
    fi
done

# A dashboard sign-in must outlive juniper-canopy: canopy itself has to use this Redis, and the session key has to be fixed.
step "Check that a dashboard sign-in outlives a restart of juniper-canopy"

canopy_url="http://127.0.0.1:18050"
session_cookie=""
forward_canopy() {
    kubectl port-forward -n "$NAMESPACE" "service/$(service_of canopy)" 18050:8050 >/dev/null &
    forward_pid=$!
    curl -fsS --retry 20 --retry-connrefused --retry-delay 1 -o /dev/null "$canopy_url/v1/health/live"
}
session_status() { curl -s -o /dev/null -w '%{http_code}' -b "$session_cookie" "$canopy_url/api/csrf"; }

forward_canopy || true
redis_status=$(curl -s -H "X-API-Key: $CANOPY_KEY" "$canopy_url/api/v1/redis/status") || true
unsigned=$(session_status) || true
session_cookie=$(curl -s -o /dev/null -D - --data-urlencode "api_key=$CANOPY_KEY" "$canopy_url/login" | sed -n 's/^set-cookie: *\([^;]*\).*/\1/Ip') || true
signed_in=$(session_status) || true
kill "$forward_pid" 2>/dev/null || true
kubectl rollout restart -n "$NAMESPACE" "$(deployment_of canopy)" >/dev/null
kubectl rollout status -n "$NAMESPACE" "$(deployment_of canopy)" --timeout="${TIMEOUT}s" >/dev/null
forward_canopy || true
restarted=$(session_status) || true
kill "$forward_pid" 2>/dev/null || true

if grep -qE '"status": ?"UP"' <<< "$redis_status" && [[ "$unsigned $signed_in $restarted" == "401 200 200" ]]; then
    log_info "canopy reports Redis UP, and a sign-in outlives its restart"
else
    log_error "expected Redis UP and 401 200 200 (no sign-in, signed in, after a restart), got: $redis_status and $unsigned $signed_in $restarted"
    FAILED=$((FAILED + 1))
fi

# An upgrade must keep what the chart made: running pods hold the old certificate, and a new session key signs everyone out.
made_secrets() {
    for component in redis canopy; do
        kubectl get secret -n "$NAMESPACE" -o jsonpath='{.items[0].data}' -l "app.kubernetes.io/instance=${RELEASE_NAME},app.kubernetes.io/component=${component}" || return
    done
}
before=$(made_secrets)
helm upgrade "$RELEASE_NAME" "$CHART_DIR" --namespace "$NAMESPACE" --reuse-values --wait --timeout "${TIMEOUT}s" >/dev/null
if [[ "$before" == *tls.key*session_key* && "$(made_secrets)" == "$before" ]]; then
    log_info "helm upgrade keeps Redis's certificate and juniper-canopy's session key"
else
    log_error "helm upgrade replaced Redis's certificate or juniper-canopy's session key"
    FAILED=$((FAILED + 1))
fi

if [[ $FAILED -gt 0 ]]; then
    log_error "$FAILED Redis check(s) failed."
    exit 1
fi

# ── Step: Helm test ──────────────────────────────────────────────
step "Run Helm tests"

helm test "$RELEASE_NAME" --namespace "$NAMESPACE" --timeout "${TIMEOUT}s"
log_info "Helm tests passed."

# ── Step: Verify resources ────────────────────────────────────────
step "Verify resource counts"

expected_deployments=5  # data, cascor, canopy, worker, redis
expected_services=4     # data, cascor, canopy, redis
expected_pvcs=2         # data-datasets, cascor-snapshots (cascor-logs is opt-in)

actual_deployments=$(kubectl get deployments -n "$NAMESPACE" -l "app.kubernetes.io/part-of=juniper" --no-headers 2>/dev/null | wc -l)
actual_services=$(kubectl get services -n "$NAMESPACE" -l "app.kubernetes.io/part-of=juniper" --no-headers 2>/dev/null | wc -l)
actual_pvcs=$(kubectl get pvc -n "$NAMESPACE" -l "app.kubernetes.io/part-of=juniper" --no-headers 2>/dev/null | wc -l)

log_info "Deployments: $actual_deployments (expected: $expected_deployments)"
log_info "Services:    $actual_services (expected: $expected_services)"
log_info "PVCs:        $actual_pvcs (expected: $expected_pvcs)"

if [[ "$actual_deployments" -lt "$expected_deployments" ]]; then
    log_error "Expected at least $expected_deployments deployments, got $actual_deployments"
    exit 1
fi

if [[ "$actual_pvcs" -ne "$expected_pvcs" ]]; then
    log_error "Expected $expected_pvcs PVCs, got $actual_pvcs"
    exit 1
fi

# ── Done ──────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  All integration tests passed!${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
