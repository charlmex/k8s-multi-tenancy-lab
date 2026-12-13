#!/usr/bin/env bash
# Checks the end state of the tutorial (after chapter 8). Run it after
# `make tutorial`, or after working through the chapters by hand.
# shellcheck source=../scripts/lib.sh
source "$(dirname "$0")/../scripts/lib.sh"

[[ -n ${GITHUB_STEP_SUMMARY:-} ]] && printf '## End state\n\n| Check | Result |\n|---|---|\n' >>"$GITHUB_STEP_SUMMARY"

echo "== Cluster and tenants"
expect_eq "one node in the prod pool" 1 "$(kubectl get nodes -l pool=prod --no-headers | wc -l | tr -d ' ')"
expect_eq "one node in the nonprod pool" 1 "$(kubectl get nodes -l pool=nonprod --no-headers | wc -l | tr -d ' ')"
for t in dev test prod; do
  expect_eq "tenant $t is Active" Active "$(kubectl get tenant "$t" -o jsonpath='{.status.state}')"
done
for pair in dev-apps:dev test-apps:test prod-apps:prod dev-exp-a:dev dev-exp-b:dev; do
  ns=${pair%%:*} tenant=${pair##*:}
  expect_eq "$ns belongs to tenant $tenant" "$tenant" \
    "$(kubectl get ns "$ns" -o jsonpath='{.metadata.labels.capsule\.clastix\.io/tenant}')"
done
expect_eq "the test tenant is back to 1 namespace" 1 "$(kubectl get tenant test -o jsonpath='{.status.size}')"

echo "== What each tenant namespace got from Capsule"
for ns in dev-apps test-apps prod-apps dev-exp-a; do
  expect_ok "$ns has a resource quota, limit range and network policy" \
    bash -c "kubectl -n $ns get resourcequota -o name | grep -q . && kubectl -n $ns get limitrange -o name | grep -q . && kubectl -n $ns get networkpolicy -o name | grep -q ."
done

echo "== Placement"
expect_eq "dev pods run on the nonprod pool" nonprod "$(pod_pool dev-apps echo)"
expect_eq "test pods run on the nonprod pool" nonprod "$(pod_pool test-apps echo)"
expect_eq "prod pods run on the prod pool" prod "$(pod_pool prod-apps echo)"
expect_eq "virtual cluster pods run on the nonprod pool" nonprod "$(pod_pool dev-exp-a client-x-default-x-exp-a)"

echo "== Helm releases"
for e in dev test prod; do
  expect_ok "hello is deployed in $e-apps" bash -c "helm -n $e-apps status hello | grep -q 'STATUS: deployed'"
done
expect_eq "prod runs 2 replicas of hello" 2 "$(kubectl -n prod-apps get deploy hello -o jsonpath='{.status.readyReplicas}')"

echo "== Permissions"
expect_eq "alice can deploy to dev-apps" yes "$(kubectl --context alice auth can-i create deployments -n dev-apps)"
expect_eq "alice can deploy to test-apps" yes "$(kubectl --context alice auth can-i create deployments -n test-apps)"
expect_eq "alice can read prod-apps" yes "$(kubectl --context alice auth can-i list pods -n prod-apps)"
expect_eq "alice can't deploy to prod-apps" no "$(kubectl --context alice auth can-i create deployments -n prod-apps)"
expect_eq "rita can deploy to prod-apps" yes "$(kubectl --context rita auth can-i create deployments -n prod-apps)"
expect_eq "rita has no access to dev-apps" no "$(kubectl --context rita auth can-i list pods -n dev-apps)"
expect_eq "alice can't install CRDs" no "$(kubectl --context alice auth can-i create customresourcedefinitions)"

echo "== Shared cluster vs virtual clusters"
expect_fail "the host has no Widget CRD" kubectl get crd widgets.lab.example.com
expect_fail "no broken webhook is left on the host" kubectl get validatingwebhookconfiguration broken-experiment
for vc in exp-a exp-b; do
  expect_eq "virtual cluster $vc is running" 1 "$(kubectl -n "dev-$vc" get deploy "$vc" -o jsonpath='{.status.readyReplicas}')"
done

summary
