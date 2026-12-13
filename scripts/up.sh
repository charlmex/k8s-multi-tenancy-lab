#!/usr/bin/env bash
# Build the lab: one kind cluster with two node pools, Capsule, and the
# dev/test/prod tenants. Safe to run twice.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/versions.env"
CLUSTER=tenancy-lab

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  kind create cluster --config "$ROOT/kind/cluster.yaml" ${KIND_NODE_IMAGE:+--image "$KIND_NODE_IMAGE"} --wait 120s
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

echo "==> Capsule $CAPSULE_VERSION"
helm upgrade --install capsule oci://ghcr.io/projectcapsule/charts/capsule \
  --version "$CAPSULE_VERSION" -n capsule-system --create-namespace \
  -f "$ROOT/capsule/values.yaml" --wait --timeout 5m

echo "==> Tenants"
# The Tenant webhook may need a few seconds after the rollout to serve.
for i in $(seq 1 30); do
  kubectl apply -f "$ROOT/capsule/tenants/" && break
  echo "   waiting for the Capsule webhook ($i)"; sleep 5
done
kubectl wait tenant --all --for=jsonpath='{.status.state}'=Active --timeout=120s
kubectl get tenants
