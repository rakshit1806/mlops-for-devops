#!/usr/bin/env bash
# Install cert-manager + KServe on a local kind cluster (Phase 1).
# Usage: ./setup-kserve-kind.sh
set -euo pipefail

CERT_MANAGER_VERSION="${CERT_MANAGER_VERSION:-v1.19.0}"
KSERVE_CHART_VERSION="${KSERVE_CHART_VERSION:-v0.16.0}"

echo "==> cert-manager ${CERT_MANAGER_VERSION}"
kubectl apply -f "https://github.com/cert-manager/cert-manager/releases/download/${CERT_MANAGER_VERSION}/cert-manager.yaml"
kubectl wait --for=condition=Available deployment/cert-manager -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-webhook -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-cainjector -n cert-manager --timeout=300s

echo "==> KServe CRDs"
if helm status kserve-crd -n kserve &>/dev/null; then
  echo "    kserve-crd already installed, skipping"
else
  helm install kserve-crd oci://ghcr.io/kserve/charts/kserve-crd \
    --version "${KSERVE_CHART_VERSION}" \
    -n kserve --create-namespace
fi

install_or_upgrade_kserve() {
  helm upgrade --install kserve oci://ghcr.io/kserve/charts/kserve \
    --version "${KSERVE_CHART_VERSION}" \
    --set kserve.controller.deploymentMode=Standard \
    -n kserve
}

echo "==> KServe controller (first pass)"
install_or_upgrade_kserve || true

echo "==> Waiting for KServe webhook"
for _ in $(seq 1 60); do
  ready=false
  endpoints=false
  kubectl wait --for=condition=Ready pod -l control-plane=kserve-controller-manager -n kserve --timeout=10s 2>/dev/null && ready=true
  kubectl get endpoints -n kserve kserve-webhook-server-service -o jsonpath='{.subsets[0].addresses[0].ip}' 2>/dev/null | grep -q . && endpoints=true
  if [[ "$ready" == true && "$endpoints" == true ]]; then
    break
  fi
  sleep 5
done

echo "==> KServe controller (second pass — applies ClusterServingRuntimes)"
install_or_upgrade_kserve

echo "==> Done"
helm list -n kserve
kubectl get pods -n kserve
kubectl get crd inferenceservices.serving.kserve.io