#!/usr/bin/env bash
# init.sh - Check prerequisites, start Docker, and configure Helm repositories
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

# ---------------------------------------------------------------------------
# 1. Verify required CLI tools
# ---------------------------------------------------------------------------
log_section "Checking prerequisites"

MISSING=0
for tool in docker k3d kubectl helm; do
  if command -v "${tool}" &>/dev/null; then
    log_info "${tool} found: $(command -v "${tool}")"
  else
    log_error "${tool} is NOT installed."
    MISSING=1
  fi
done

if [ "${MISSING}" -eq 1 ]; then
  echo ""
  log_error "Install the missing tools before continuing:"
  log_info "  docker  -> https://docs.docker.com/get-docker/"
  log_info "  k3d     -> https://k3d.io/#installation"
  log_info "  kubectl -> https://kubernetes.io/docs/tasks/tools/"
  log_info "  helm    -> https://helm.sh/docs/intro/install/"
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. Verify Docker daemon is running
# ---------------------------------------------------------------------------
if ! docker info &>/dev/null; then
  log_error "Docker daemon is not running. Please start Docker and try again."
  exit 1
fi
log_info "Docker daemon is running."

# ---------------------------------------------------------------------------
# 3. Add / update Helm repositories
# ---------------------------------------------------------------------------
log_section "Configuring Helm repositories"

helm repo add kong       https://charts.konghq.com              2>/dev/null || true
helm repo add k8gb       https://www.k8gb.io                    2>/dev/null || true
helm repo add external-dns https://kubernetes-sigs.github.io/external-dns/ 2>/dev/null || true
helm repo add bitnami    https://charts.bitnami.com/bitnami      2>/dev/null || true

log_info "Updating Helm repo index..."
helm repo update

log_section "Initialization complete"
