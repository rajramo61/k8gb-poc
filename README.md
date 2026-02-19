# k8gb POC - Multi-Cluster Global Server Load Balancing

A proof-of-concept setup for [k8gb](https://www.k8gb.io/) (Kubernetes Global Balancer) using two local k3d clusters with Kong Ingress Controller, ExternalDNS, and Gateway API.

## Prerequisites

Install these tools before running the scripts:

| Tool | Install |
|------|---------|
| Docker | https://docs.docker.com/get-docker/ |
| k3d | https://k3d.io/#installation |
| kubectl | https://kubernetes.io/docs/tasks/tools/ |
| Helm | https://helm.sh/docs/intro/install/ |

## Quick Start

### 1. Create both clusters

```bash
./scripts/create-clusters.sh us eu
```

This single command will:

1. **Init** - verify prerequisites and add Helm repos (`kong`, `k8gb`, `external-dns`)
2. **Network** - create a shared Docker network (`k8gb-net`) for cross-cluster communication
3. **Clusters** - spin up two k3d clusters (1 server + 3 worker nodes each)
4. **Gateway API** - install Gateway API CRDs (v1.2.0)
5. **Kong** - deploy Kong Ingress Controller via `kong/ingress` Helm chart
6. **k8gb** - deploy k8gb with CoreDNS, configured for cross-cluster GSLB
7. **ExternalDNS** - deploy ExternalDNS with a lightweight ETCD backend

Each cluster is sized with 3 worker nodes to comfortably run 10+ application deployments on top of the infrastructure components.

### 2. Verify the setup

```bash
# Check all pods on both clusters
kubectl --context k3d-us get pods -A
kubectl --context k3d-eu get pods -A

# Check Helm releases
helm --kube-context k3d-us list -A
helm --kube-context k3d-eu list -A
```

### 3. Destroy clusters

```bash
./scripts/destroy-clusters.sh us eu
```

## Switching Cluster Contexts

After creation, two kubectl contexts are available:

```bash
# Switch to the US cluster
kubectl config use-context k3d-us

# Switch to the EU cluster
kubectl config use-context k3d-eu

# Run commands against a specific cluster without switching
kubectl --context k3d-us get pods -A
kubectl --context k3d-eu get pods -A

# List all available contexts
kubectl config get-contexts
```

## Cluster Details

| Cluster | kubectl context | HTTP (host) | HTTPS (host) |
|---------|----------------|-------------|--------------|
| us | `k3d-us` | `localhost:8080` | `localhost:8443` |
| eu | `k3d-eu` | `localhost:8180` | `localhost:8543` |

## Deployed Components

| Component | Namespace | Helm Chart | Pinned Version | Description |
|-----------|-----------|------------|----------------|-------------|
| Gateway API CRDs | N/A (cluster-scoped) | N/A (kubectl apply) | v1.2.0 | Standard Gateway API resource definitions (GatewayClass, Gateway, HTTPRoute, etc.) |
| Kong Ingress Controller | `kong` | `kong/ingress` | 0.22.0 | Ingress controller and API gateway with Gateway API support |
| k8gb | `k8gb` | `k8gb/k8gb` | v0.18.0 | Global Server Load Balancer with CoreDNS for cross-cluster DNS |
| ExternalDNS | `external-dns` | `external-dns/external-dns` | 1.20.0 | DNS record automation with CoreDNS/ETCD provider |
| ETCD | `external-dns` | N/A (manifest) | v3.5.17 | Lightweight key-value store backing ExternalDNS |

## k8gb Configuration

| Setting | Value |
|---------|-------|
| Load-balanced DNS zone | `cloud.example.com` |
| Parent DNS zone | `example.com` |
| Geo tags | Cluster names passed to the script (e.g. `us`, `eu`) |
| Reconcile interval | 10 seconds |

The two clusters communicate via a shared Docker network (`k8gb-net`). Each cluster's k8gb instance points to the other cluster's server node IP for edge DNS resolution.

## Running Init Separately

If you only want to check prerequisites and set up Helm repos without creating clusters:

```bash
./scripts/init.sh
```

## Scripts Reference

| Script | Purpose |
|--------|---------|
| `scripts/init.sh` | Check prerequisites (docker, k3d, kubectl, helm), add Helm repos |
| `scripts/common.sh` | Shared configuration variables, logging helpers, utility functions |
| `scripts/create-clusters.sh` | Create clusters and deploy all components |
| `scripts/destroy-clusters.sh` | Delete clusters and remove the Docker network |

## Slow Machines

All timeouts are scaled by the `TIMEOUT_SCALE` environment variable (default: `1`). On slower hardware, increase it:

```bash
TIMEOUT_SCALE=3 ./scripts/create-clusters.sh us eu
```

This multiplies every timeout (cluster creation, Helm installs, rollout waits) by the given factor.

## Customisation

Edit `scripts/common.sh` to change:

- `K3D_NETWORK` - Docker network name (default: `k8gb-net`)
- `DNS_ZONE` / `EDGE_DNS_ZONE` - k8gb DNS zones
- `GATEWAY_API_VERSION` - Gateway API CRD version
- `KONG_CHART_VERSION` / `K8GB_CHART_VERSION` / `EXTERNALDNS_CHART_VERSION` - pinned Helm chart versions
- `CLUSTER1_HTTP_PORT`, `CLUSTER1_HTTPS_PORT`, etc. - host port mappings
- Namespace names for each component
