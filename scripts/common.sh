#!/usr/bin/env bash
# common.sh - Shared configuration and utility functions for k8gb POC scripts

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
K3D_NETWORK="k8gb-net"

K8GB_NAMESPACE="k8gb"
KONG_NAMESPACE="kong"
EXTERNALDNS_NAMESPACE="external-dns"

GATEWAY_API_VERSION="v1.2.0"
DNS_ZONE="cloud.example.com"
EDGE_DNS_ZONE="example.com"

# Pinned Helm chart versions (tested against these)
KONG_CHART_VERSION="0.22.0"
K8GB_CHART_VERSION="v0.18.0"
EXTERNALDNS_CHART_VERSION="1.20.0"

# Multiply all timeouts by this factor (e.g. TIMEOUT_SCALE=2 on slow machines).
# Override via environment: TIMEOUT_SCALE=3 ./scripts/create-clusters.sh us eu
TIMEOUT_SCALE="${TIMEOUT_SCALE:-1}"

# Port mappings per cluster (host -> container)
CLUSTER1_HTTP_PORT=8080
CLUSTER1_HTTPS_PORT=8443
CLUSTER2_HTTP_PORT=8180
CLUSTER2_HTTPS_PORT=8543

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*"; }
log_section() { echo -e "\n${BLUE}====  $*  ====${NC}\n"; }

# ---------------------------------------------------------------------------
# Utility functions
# ---------------------------------------------------------------------------

# Return a timeout value scaled by TIMEOUT_SCALE.
# Usage: scaled_timeout <base-seconds>
scaled_timeout() {
  echo $(( $1 * TIMEOUT_SCALE ))
}

# Wait for all pods in a namespace to become Ready.
# Usage: wait_for_pods <kubectl-context> <namespace> [timeout-seconds]
wait_for_pods() {
  local context="$1"
  local namespace="$2"
  local timeout="${3:-300}"

  log_info "Waiting for pods in '${namespace}' on context '${context}' (timeout ${timeout}s)..."

  local end_time=$(( $(date +%s) + timeout ))
  while true; do
    local not_ready
    not_ready=$(kubectl --context "${context}" get pods -n "${namespace}" \
      --no-headers 2>/dev/null | grep -cv "Running\|Completed\|Succeeded" || true)

    if [ "${not_ready}" -eq 0 ] 2>/dev/null; then
      log_info "All pods in '${namespace}' are ready."
      return 0
    fi

    if [ "$(date +%s)" -ge "${end_time}" ]; then
      log_warn "Timeout waiting for pods in '${namespace}'. Some pods may not be ready yet."
      kubectl --context "${context}" get pods -n "${namespace}" --no-headers 2>/dev/null || true
      return 0
    fi

    sleep 5
  done
}

# Get the Docker-internal IP of a k3d node on the shared network.
# Usage: get_cluster_ip <cluster-name>
get_cluster_ip() {
  local cluster_name="$1"
  docker inspect "k3d-${cluster_name}-server-0" \
    -f "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}" 2>/dev/null
}
