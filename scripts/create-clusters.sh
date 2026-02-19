#!/usr/bin/env bash
# create-clusters.sh - Create two k3d clusters and deploy k8gb, Kong, ExternalDNS, and Gateway API.
#
# Usage:
#   ./scripts/create-clusters.sh <cluster1-name> <cluster2-name>
#
# Example:
#   ./scripts/create-clusters.sh us eu
#
# Each cluster is created with 1 server + 3 agents (worker nodes) so it can
# comfortably run 10+ application deployments alongside the infrastructure
# components (Kong, k8gb, ExternalDNS).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------
usage() {
  cat <<EOF
Usage: $0 <cluster1-name> <cluster2-name>

Creates two local k3d Kubernetes clusters configured with:
  - Gateway API CRDs
  - Kong Ingress Controller (with Gateway API support)
  - k8gb (Global Server Load Balancing)
  - ExternalDNS (with CoreDNS/ETCD backend)

Cluster names are used as k8gb geo-tags and k3d cluster names.
kubectl contexts will be named k3d-<name>.

Example:
  $0 us eu
EOF
  exit 1
}

[ $# -ne 2 ] && usage

CLUSTER1_NAME="$1"
CLUSTER2_NAME="$2"
CLUSTER1_CTX="k3d-${CLUSTER1_NAME}"
CLUSTER2_CTX="k3d-${CLUSTER2_NAME}"

# ---------------------------------------------------------------------------
# 1. Initialise (prerequisites + helm repos)
# ---------------------------------------------------------------------------
log_section "Step 1/7 - Initialisation"
"${SCRIPT_DIR}/init.sh"

# ---------------------------------------------------------------------------
# 2. Create shared Docker network
# ---------------------------------------------------------------------------
log_section "Step 2/7 - Docker network"
if docker network inspect "${K3D_NETWORK}" &>/dev/null; then
  log_info "Network '${K3D_NETWORK}' already exists."
else
  docker network create "${K3D_NETWORK}"
  log_info "Created Docker network '${K3D_NETWORK}'."
fi

# ---------------------------------------------------------------------------
# 3. Create k3d clusters
# ---------------------------------------------------------------------------
create_cluster() {
  local name="$1"
  local http_port="$2"
  local https_port="$3"

  if k3d cluster get "${name}" &>/dev/null; then
    log_warn "Cluster '${name}' already exists — skipping creation."
    return 0
  fi

  log_info "Creating k3d cluster '${name}' (1 server + 3 agents)..."
  k3d cluster create "${name}" \
    --servers 1 \
    --agents 3 \
    --port "${http_port}:80@loadbalancer" \
    --port "${https_port}:443@loadbalancer" \
    --network "${K3D_NETWORK}" \
    --k3s-arg "--disable=traefik@server:*" \
    --wait \
    --timeout "$(scaled_timeout 180)s"

  log_info "Cluster '${name}' created."
}

log_section "Step 3/7 - Creating Kubernetes clusters"
create_cluster "${CLUSTER1_NAME}" "${CLUSTER1_HTTP_PORT}" "${CLUSTER1_HTTPS_PORT}"
create_cluster "${CLUSTER2_NAME}" "${CLUSTER2_HTTP_PORT}" "${CLUSTER2_HTTPS_PORT}"

# ---------------------------------------------------------------------------
# 4. Install Gateway API CRDs
# ---------------------------------------------------------------------------
install_gateway_api() {
  local ctx="$1"
  log_info "Installing Gateway API CRDs (${GATEWAY_API_VERSION}) on ${ctx}..."
  kubectl --context "${ctx}" apply -f \
    "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"
}

log_section "Step 4/7 - Gateway API CRDs"
install_gateway_api "${CLUSTER1_CTX}"
install_gateway_api "${CLUSTER2_CTX}"

# ---------------------------------------------------------------------------
# 5. Install Kong Ingress Controller
# ---------------------------------------------------------------------------
install_kong() {
  local ctx="$1"

  log_info "Installing Kong Ingress Controller on ${ctx}..."
  kubectl --context "${ctx}" create namespace "${KONG_NAMESPACE}" 2>/dev/null || true

  helm upgrade --install kong kong/ingress \
    --kube-context "${ctx}" \
    --namespace "${KONG_NAMESPACE}" \
    --version "${KONG_CHART_VERSION}" \
    --set gateway.proxy.type=NodePort \
    --wait --timeout "$(scaled_timeout 300)s"

  wait_for_pods "${ctx}" "${KONG_NAMESPACE}"
}

log_section "Step 5/7 - Kong Ingress Controller"
install_kong "${CLUSTER1_CTX}"
install_kong "${CLUSTER2_CTX}"

# ---------------------------------------------------------------------------
# 6. Install k8gb
# ---------------------------------------------------------------------------
install_k8gb() {
  local ctx="$1"
  local geo_tag="$2"
  local ext_geo_tag="$3"
  local peer_ip="$4"

  log_info "Installing k8gb on ${ctx} (geo: ${geo_tag}, peer: ${ext_geo_tag} @ ${peer_ip})..."

  local values_file="/tmp/k8gb-values-$$.yaml"

  cat > "${values_file}" <<YAML
k8gb:
  clusterGeoTag: "${geo_tag}"
  extGslbClustersGeoTags: "${ext_geo_tag}"
  dnsZones:
    - parentZone: "${EDGE_DNS_ZONE}"
      loadBalancedZone: "${DNS_ZONE}"
      dnsZoneNegTTL: 30
  edgeDNSServers:
    - "${peer_ip}"
  reconcileRequeueSeconds: 10
  log:
    format: simple
    level: info
coredns:
  isClusterService: false
  serviceType: LoadBalancer
YAML

  kubectl --context "${ctx}" create namespace "${K8GB_NAMESPACE}" 2>/dev/null || true

  helm upgrade --install k8gb k8gb/k8gb \
    --kube-context "${ctx}" \
    --namespace "${K8GB_NAMESPACE}" \
    --version "${K8GB_CHART_VERSION}" \
    -f "${values_file}" \
    --wait --timeout "$(scaled_timeout 300)s"

  rm -f "${values_file}"
  wait_for_pods "${ctx}" "${K8GB_NAMESPACE}"
}

log_section "Step 6/7 - k8gb (Global Server Load Balancing)"

CLUSTER1_IP=$(get_cluster_ip "${CLUSTER1_NAME}")
CLUSTER2_IP=$(get_cluster_ip "${CLUSTER2_NAME}")
log_info "Cluster '${CLUSTER1_NAME}' node IP: ${CLUSTER1_IP}"
log_info "Cluster '${CLUSTER2_NAME}' node IP: ${CLUSTER2_IP}"

install_k8gb "${CLUSTER1_CTX}" "${CLUSTER1_NAME}" "${CLUSTER2_NAME}" "${CLUSTER2_IP}"
install_k8gb "${CLUSTER2_CTX}" "${CLUSTER2_NAME}" "${CLUSTER1_NAME}" "${CLUSTER1_IP}"

# ---------------------------------------------------------------------------
# 7. Install ExternalDNS (with lightweight ETCD for the CoreDNS provider)
# ---------------------------------------------------------------------------
install_external_dns() {
  local ctx="$1"

  log_info "Deploying ExternalDNS (with ETCD backend) on ${ctx}..."

  kubectl --context "${ctx}" create namespace "${EXTERNALDNS_NAMESPACE}" 2>/dev/null || true

  # Deploy a single-node ETCD used by ExternalDNS as a CoreDNS record store.
  kubectl --context "${ctx}" apply -n "${EXTERNALDNS_NAMESPACE}" -f - <<'ETCD_MANIFEST'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: etcd
  labels:
    app: external-dns-etcd
spec:
  replicas: 1
  selector:
    matchLabels:
      app: external-dns-etcd
  template:
    metadata:
      labels:
        app: external-dns-etcd
    spec:
      containers:
      - name: etcd
        image: quay.io/coreos/etcd:v3.5.17
        command: ["etcd"]
        args:
          - --listen-client-urls=http://0.0.0.0:2379
          - --advertise-client-urls=http://etcd.external-dns.svc:2379
          - --data-dir=/var/lib/etcd
        ports:
        - containerPort: 2379
          name: client
        resources:
          requests:
            cpu: 50m
            memory: 64Mi
          limits:
            cpu: 200m
            memory: 128Mi
---
apiVersion: v1
kind: Service
metadata:
  name: etcd
spec:
  selector:
    app: external-dns-etcd
  ports:
  - port: 2379
    targetPort: 2379
    name: client
ETCD_MANIFEST

  kubectl --context "${ctx}" -n "${EXTERNALDNS_NAMESPACE}" \
    rollout status deployment/etcd --timeout="$(scaled_timeout 120)s"

  # Install ExternalDNS with the CoreDNS (ETCD) provider.
  helm upgrade --install external-dns external-dns/external-dns \
    --kube-context "${ctx}" \
    --namespace "${EXTERNALDNS_NAMESPACE}" \
    --version "${EXTERNALDNS_CHART_VERSION}" \
    --set provider.name=coredns \
    --set "sources[0]=ingress" \
    --set "sources[1]=service" \
    --set policy=upsert-only \
    --set "env[0].name=ETCD_URLS" \
    --set "env[0].value=http://etcd.${EXTERNALDNS_NAMESPACE}.svc:2379" \
    --wait --timeout "$(scaled_timeout 300)s"

  wait_for_pods "${ctx}" "${EXTERNALDNS_NAMESPACE}"
}

log_section "Step 7/7 - ExternalDNS"
install_external_dns "${CLUSTER1_CTX}"
install_external_dns "${CLUSTER2_CTX}"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
log_section "Setup complete"

cat <<EOF
Clusters:
  ${CLUSTER1_NAME}  ->  context: ${CLUSTER1_CTX}  |  HTTP localhost:${CLUSTER1_HTTP_PORT}  |  HTTPS localhost:${CLUSTER1_HTTPS_PORT}
  ${CLUSTER2_NAME}  ->  context: ${CLUSTER2_CTX}  |  HTTP localhost:${CLUSTER2_HTTP_PORT}  |  HTTPS localhost:${CLUSTER2_HTTPS_PORT}

Components deployed on both clusters:
  - Gateway API CRDs   (${GATEWAY_API_VERSION})
  - Kong Ingress Controller  (namespace: ${KONG_NAMESPACE})
  - k8gb GSLB                (namespace: ${K8GB_NAMESPACE})
  - ExternalDNS + ETCD       (namespace: ${EXTERNALDNS_NAMESPACE})

k8gb configuration:
  DNS zone      : ${DNS_ZONE}
  Edge DNS zone : ${EDGE_DNS_ZONE}
  Geo tags      : ${CLUSTER1_NAME}, ${CLUSTER2_NAME}

Switch between clusters:
  kubectl config use-context ${CLUSTER1_CTX}
  kubectl config use-context ${CLUSTER2_CTX}
EOF
