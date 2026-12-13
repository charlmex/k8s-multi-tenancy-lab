#!/usr/bin/env bash
# vcluster inside the dev tenant: each experiment gets its own control plane.
# shellcheck source=../scripts/lib.sh
source "$(dirname "$0")/../scripts/lib.sh"
S="vcluster"

echo "== vcluster: experiments with their own control plane"

# A developer creates the experiment namespaces in their own tenant.
expect_ok "$S" "alice creates dev-exp-a in the dev tenant" create_ns_as dev dev-exp-a "${ALICE[@]}"
expect_ok "$S" "alice creates dev-exp-b in the dev tenant" create_ns_as dev dev-exp-b "${ALICE[@]}"

# Helm 3 reads a chart name as a local path first, and this repo has a
# vcluster/ folder. Run helm from an empty directory so "vcluster" always
# means the chart from --repo.
HELM_TMP=$(mktemp -d)
for vc in exp-a exp-b; do
  (cd "$HELM_TMP" && helm upgrade --install "$vc" vcluster --repo https://charts.loft.sh \
    --version "$VCLUSTER_VERSION" -n "dev-$vc" -f "$ROOT/vcluster/vcluster.yaml" >/dev/null) &
done
wait
rmdir "$HELM_TMP"
# Without persistence the control plane is a Deployment, with it a
# StatefulSet. Wait for whichever exists, then for its kubeconfig Secret.
for vc in exp-a exp-b; do
  kind=deployment
  kubectl -n "dev-$vc" get statefulset "$vc" >/dev/null 2>&1 && kind=statefulset
  if ! kubectl -n "dev-$vc" rollout status "$kind/$vc" --timeout=300s; then
    kubectl -n "dev-$vc" describe pods | tail -40
    kubectl -n "dev-$vc" get events --sort-by=.lastTimestamp | tail -20
  fi
  for _ in $(seq 1 60); do
    kubectl -n "dev-$vc" get secret "vc-$vc" >/dev/null 2>&1 && break; sleep 2
  done
done

# Background port-forwards give each virtual API server a local address.
start_pf() { # vcluster port
  kubectl -n "dev-$1" port-forward "svc/$1" "$2:443" >/dev/null 2>&1 &
  PF_PIDS+=("$!")
  kubectl -n "dev-$1" get secret "vc-$1" -o jsonpath='{.data.config}' | base64 -d |
    sed "s#server: https://[^ ]*#server: https://localhost:$2#" >"$ROOT/.kubeconfig-$1"
}
PF_PIDS=()
trap 'kill "${PF_PIDS[@]}" 2>/dev/null' EXIT
start_pf exp-a 11443
start_pf exp-b 12443
va() { kubectl --kubeconfig "$ROOT/.kubeconfig-exp-a" "$@"; }
vb() { kubectl --kubeconfig "$ROOT/.kubeconfig-exp-b" "$@"; }
for _ in $(seq 1 30); do
  va get --raw /readyz >/dev/null 2>&1 && vb get --raw /readyz >/dev/null 2>&1 && break; sleep 2
done

expect_ok "$S" "exp-a answers as its own API server" va get namespaces
expect_ok "$S" "exp-b answers as its own API server" vb get namespaces

# --- CRDs stay inside the experiment ----------------------------------------
va apply -f "$ROOT/manifests/widget-crd.yaml" >/dev/null
va wait crd/widgets.lab.example.com --for=condition=Established --timeout=60s >/dev/null
expect_ok "$S" "the Widget CRD is installed in exp-a" va apply -f "$ROOT/manifests/widget.yaml"
expect_ok "$S" "a Widget can be read back in exp-a" va get widget first
expect_denied "$S" "the host cluster has no Widget CRD" 'not ?found' \
  kubectl get crd widgets.lab.example.com
expect_denied "$S" "exp-b has no Widget CRD" 'not ?found' \
  vb get crd widgets.lab.example.com

# --- A broken webhook only breaks its own experiment ------------------------
va apply -f "$ROOT/manifests/broken-webhook.yaml" >/dev/null
sleep 3
expect_denied "$S" "the broken webhook blocks ConfigMaps in exp-a" 'webhook|failed calling|not found' \
  va -n default create configmap blocked
expect_ok "$S" "exp-b is not affected" vb -n default create configmap fine
expect_ok "$S" "prod on the host is not affected" kubectl "${RITA[@]}" -n prod-apps create configmap fine
expect_ok "$S" "dev on the host is not affected" kubectl "${ALICE[@]}" -n dev-apps create configmap fine

# --- The experiment still lives inside the dev tenant -----------------------
va -n default apply -f "$ROOT/manifests/echo.yaml" >/dev/null
va -n default wait pod/client --for=condition=Ready --timeout=180s >/dev/null
HOST_POD=$(kubectl -n dev-exp-a get pods -l vcluster.loft.sh/managed-by=exp-a \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep '^client' | head -1)
expect_ok "$S" "exp-a's pods run as real pods in the host namespace dev-exp-a" test -n "$HOST_POD"
expect_eq "$S" "exp-a's pods are pinned to the nonprod pool by the dev tenant" nonprod \
  "$(pod_pool dev-exp-a "$HOST_POD")"
expect_ok "$S" "the dev tenant's quota is applied to dev-exp-a" \
  bash -c "kubectl -n dev-exp-a get resourcequota -o name | grep -q ."
PROD_IP=$(kubectl -n prod-apps get svc echo -o jsonpath='{.spec.clusterIP}')
expect_blocked "$S" "an experiment can't reach prod (tenant network policy)" default client "$PROD_IP:8080" \
  --kubeconfig "$ROOT/.kubeconfig-exp-a"

summary
