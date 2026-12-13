#!/usr/bin/env bash
# What Capsule gives dev, test and prod on one shared cluster.
# shellcheck source=../scripts/lib.sh
source "$(dirname "$0")/../scripts/lib.sh"
S="Capsule"

echo "== Capsule: tenants as environments"

# --- Namespaces are self-service, but only inside your own tenant ----------
expect_ok "$S" "alice (developer) creates dev-apps in the dev tenant" create_ns_as dev dev-apps "${ALICE[@]}"
expect_ok "$S" "alice creates test-apps in the test tenant" create_ns_as test test-apps "${ALICE[@]}"
expect_ok "$S" "rita (release manager) creates prod-apps in the prod tenant" create_ns_as prod prod-apps "${RITA[@]}"
expect_denied "$S" "alice can't create a namespace in the prod tenant" 'denied|forbidden|not.*owner|unable' \
  create_ns_as prod prod-alice "${ALICE[@]}"
expect_denied "$S" "a dev namespace must be named dev-*" 'prefix|denied' \
  create_ns_as dev scratch "${ALICE[@]}"
expect_eq "$S" "dev-apps is labelled as part of the dev tenant" dev \
  "$(kubectl get ns dev-apps -o jsonpath='{.metadata.labels.capsule\.clastix\.io/tenant}')"

# The test tenant may have 3 namespaces. test-apps is the first. Capsule
# counts namespaces in the tenant's status, so wait for it to catch up.
expect_ok "$S" "alice creates test-two" create_ns_as test test-two "${ALICE[@]}"
expect_ok "$S" "alice creates test-three" create_ns_as test test-three "${ALICE[@]}"
kubectl wait tenant/test --for=jsonpath='{.status.size}'=3 --timeout=60s >/dev/null
expect_denied "$S" "the test tenant's namespace quota (3) stops a 4th namespace" 'quota|exceed|limit' \
  create_ns_as test test-four "${ALICE[@]}"

# --- RBAC follows the tenant ------------------------------------------------
# Capsule writes the tenant's RoleBindings into a namespace just after it is
# created. Wait for prod-apps to have alice's read-only binding.
for _ in $(seq 1 30); do
  [[ $(kubectl auth can-i list pods -n prod-apps "${ALICE[@]}") == yes ]] && break; sleep 2
done
expect_eq "$S" "alice can deploy to dev-apps" yes "$(kubectl auth can-i create deployments -n dev-apps "${ALICE[@]}")"
expect_eq "$S" "alice can read prod-apps" yes "$(kubectl auth can-i list pods -n prod-apps "${ALICE[@]}")"
expect_eq "$S" "alice can't deploy to prod-apps" no "$(kubectl auth can-i create deployments -n prod-apps "${ALICE[@]}")"
expect_eq "$S" "rita has no rights in dev-apps" no "$(kubectl auth can-i list pods -n dev-apps "${RITA[@]}")"

# --- Workloads: node pools and network policies -----------------------------
kubectl "${ALICE[@]}" -n dev-apps apply -f "$ROOT/manifests/echo.yaml" >/dev/null
kubectl "${ALICE[@]}" -n test-apps apply -f "$ROOT/manifests/echo.yaml" >/dev/null
kubectl "${RITA[@]}" -n prod-apps apply -f "$ROOT/manifests/echo.yaml" >/dev/null
for ns in dev-apps test-apps prod-apps; do
  kubectl -n "$ns" wait pod --all --for=condition=Ready --timeout=180s >/dev/null ||
    kubectl -n "$ns" describe pods | tail -30
done

expect_eq "$S" "dev pods run on the nonprod node pool" nonprod "$(pod_pool dev-apps echo)"
expect_eq "$S" "test pods run on the nonprod node pool" nonprod "$(pod_pool test-apps echo)"
expect_eq "$S" "prod pods run on the prod node pool" prod "$(pod_pool prod-apps echo)"

expect_ok "$S" "dev → dev traffic is allowed" can_connect dev-apps client echo.dev-apps:8080
expect_ok "$S" "prod → prod traffic is allowed" can_connect prod-apps client echo.prod-apps:8080
expect_blocked "$S" "test → dev traffic is blocked by the tenant network policy" test-apps client echo.dev-apps:8080
expect_blocked "$S" "dev → prod traffic is blocked by the tenant network policy" dev-apps client echo.prod-apps:8080

# --- One resource budget per tenant -----------------------------------------
expect_denied "$S" "a pod asking for more memory than the dev tenant's quota is rejected" 'quota|exceed' \
  kubectl "${ALICE[@]}" -n dev-apps run greedy --image=registry.k8s.io/pause:3.10 \
  --overrides='{"spec":{"containers":[{"name":"greedy","image":"registry.k8s.io/pause:3.10","resources":{"requests":{"memory":"8Gi"},"limits":{"memory":"8Gi"}}}]}}'

summary
