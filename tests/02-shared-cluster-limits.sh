#!/usr/bin/env bash
# What Capsule can't isolate: anything cluster-scoped. These checks pass when
# the weakness shows up, because the point is to prove it exists.
# shellcheck source=../scripts/lib.sh
source "$(dirname "$0")/../scripts/lib.sh"
S="Shared cluster"

echo "== Shared cluster: what a tenant can't contain"

# A developer who wants to try an operator can't install its CRDs.
expect_eq "$S" "alice can't install a CRD to try an operator" no \
  "$(kubectl auth can-i create customresourcedefinitions "${ALICE[@]}")"
expect_eq "$S" "alice can't install an admission webhook" no \
  "$(kubectl auth can-i create validatingwebhookconfigurations "${ALICE[@]}")"

# So an admin installs it "for dev". The CRD is cluster-scoped: prod gets it too.
kubectl apply -f "$ROOT/manifests/widget-crd.yaml" >/dev/null
kubectl wait crd/widgets.lab.example.com --for=condition=Established --timeout=60s >/dev/null
# Discovery is open to every authenticated user, so prod sees the new API.
expect_ok "$S" "a CRD installed for a dev experiment is also served to prod users" \
  kubectl "${RITA[@]}" get --raw /apis/lab.example.com/v1

# A broken webhook from a dev experiment blocks prod deploys.
expect_ok "$S" "before: rita can create a ConfigMap in prod-apps" \
  kubectl "${RITA[@]}" -n prod-apps create configmap before
kubectl apply -f "$ROOT/manifests/broken-webhook.yaml" >/dev/null
sleep 3
expect_denied "$S" "a broken webhook from a dev experiment blocks a prod deploy" 'webhook|failed calling|not found' \
  kubectl "${RITA[@]}" -n prod-apps create configmap during
kubectl delete -f "$ROOT/manifests/broken-webhook.yaml" --wait >/dev/null
sleep 3
expect_ok "$S" "after removing the webhook, prod deploys work again" \
  kubectl "${RITA[@]}" -n prod-apps create configmap after

# Clean up so the vcluster checks start from a host without the CRD.
kubectl delete -f "$ROOT/manifests/widget-crd.yaml" --wait >/dev/null

summary
