#!/usr/bin/env bash
# destroy-clusters.sh - Remove the two k3d clusters and the shared Docker network.
#
# Usage:
#   ./scripts/destroy-clusters.sh <cluster1-name> <cluster2-name>
#
# Example:
#   ./scripts/destroy-clusters.sh us eu
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

usage() {
  echo "Usage: $0 <cluster1-name> <cluster2-name>"
  exit 1
}

[ $# -ne 2 ] && usage

CLUSTER1_NAME="$1"
CLUSTER2_NAME="$2"

# ---------------------------------------------------------------------------
# Delete clusters
# ---------------------------------------------------------------------------
log_section "Deleting k3d clusters"

for name in "${CLUSTER1_NAME}" "${CLUSTER2_NAME}"; do
  if k3d cluster get "${name}" &>/dev/null; then
    log_info "Deleting cluster '${name}'..."
    k3d cluster delete "${name}"
    log_info "Cluster '${name}' deleted."
  else
    log_warn "Cluster '${name}' does not exist — nothing to delete."
  fi
done

# ---------------------------------------------------------------------------
# Remove Docker network (only if no other containers are attached)
# ---------------------------------------------------------------------------
log_section "Cleaning up Docker network"

if docker network inspect "${K3D_NETWORK}" &>/dev/null; then
  docker network rm "${K3D_NETWORK}" 2>/dev/null && \
    log_info "Removed Docker network '${K3D_NETWORK}'." || \
    log_warn "Could not remove network '${K3D_NETWORK}' (other containers may still be attached)."
else
  log_info "Network '${K3D_NETWORK}' does not exist — nothing to remove."
fi

log_section "Cleanup complete"
