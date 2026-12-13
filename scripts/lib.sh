#!/usr/bin/env bash
# Shared helpers for the test scripts: impersonated users and assertions.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=./versions.env
source "$ROOT/scripts/versions.env"

# The people in this lab. In a real cluster these groups come from the IdP
# (Keycloak, Entra ID ...). Here the admin kubeconfig impersonates them.
# alice is a developer: owner of the dev and test tenants, read-only on prod.
# rita is a release manager: owner of the prod tenant.
# shellcheck disable=SC2034 # used by the test scripts
ALICE=(--as=alice --as-group=projectcapsule.dev --as-group=app-team)
# shellcheck disable=SC2034
RITA=(--as=rita --as-group=projectcapsule.dev --as-group=release-managers)

PASS=0
FAIL=0
RESULTS="${RESULTS:-$ROOT/.results.md}"

record() { # status, suite, description, detail
  local status=$1 suite=$2 desc=$3 detail=${4:-}
  if [[ $status == pass ]]; then
    PASS=$((PASS + 1))
    echo "  ✅ $desc"
    echo "| $suite | $desc | ✅ |" >>"$RESULTS"
  else
    FAIL=$((FAIL + 1))
    echo "  ❌ $desc"
    [[ -n $detail ]] && echo "$detail" | sed 's/^/     /' | tail -15
    echo "| $suite | $desc | ❌ |" >>"$RESULTS"
    if [[ -n ${GITHUB_ACTIONS:-} ]]; then
      echo "::error title=${suite}: ${desc}::$(echo "$detail" | tail -5 | tr '\n' ' ' | cut -c1-600)"
    fi
  fi
}

# expect_ok SUITE "description" command...   -> passes if the command succeeds
expect_ok() {
  local suite=$1 desc=$2; shift 2
  local out
  if out=$("$@" 2>&1); then record pass "$suite" "$desc"; else record fail "$suite" "$desc" "$out"; fi
}

# expect_denied SUITE "description" PATTERN command...
# passes if the command fails and its output matches PATTERN (grep -E -i)
expect_denied() {
  local suite=$1 desc=$2 pattern=$3; shift 3
  local out
  if out=$("$@" 2>&1); then
    record fail "$suite" "$desc" "expected a denial, but it succeeded: $out"
  elif echo "$out" | grep -Eiq "$pattern"; then
    record pass "$suite" "$desc"
  else
    record fail "$suite" "$desc" "failed, but not with /$pattern/: $out"
  fi
}

# expect_eq SUITE "description" expected actual
expect_eq() {
  if [[ $3 == "$4" ]]; then record pass "$1" "$2"; else record fail "$1" "$2" "expected '$3', got '$4'"; fi
}

# Create a namespace as a tenant owner. Capsule needs the tenant label when
# the owner owns more than one tenant.
create_ns_as() { # tenant name user-args...
  local tenant=$1 name=$2; shift 2
  kubectl "$@" create -f - <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: $name
  labels:
    capsule.clastix.io/tenant: $tenant
YAML
}

# Pool label of the node a pod was scheduled on.
pod_pool() { # namespace pod [kubectl args...]
  local ns=$1 pod=$2; shift 2
  local node
  node=$(kubectl "$@" -n "$ns" get pod "$pod" -o jsonpath='{.spec.nodeName}')
  kubectl get node "$node" -o jsonpath='{.metadata.labels.pool}'
}

# TCP connect from a client pod to host:port, 3 second timeout. Retries a
# few times, because a new network policy or pod takes a moment to be
# programmed on the node.
can_connect() { # namespace pod target [kubectl args...]
  local ns=$1 pod=$2 target=$3; shift 3
  local out
  for _ in 1 2 3 4 5; do
    out=$(kubectl "$@" -n "$ns" exec "$pod" -- /agnhost connect "$target" --timeout=3s 2>&1) && return 0
    sleep 3
  done
  echo "$out"
  return 1
}

# Passes only if agnhost itself reports the connection as blocked, so a
# broken kubectl or port-forward can't pass as "blocked".
expect_blocked() { # suite description namespace pod target [kubectl args...]
  local suite=$1 desc=$2 ns=$3 pod=$4 target=$5; shift 5
  local out
  if out=$(kubectl "$@" -n "$ns" exec "$pod" -- /agnhost connect "$target" --timeout=3s 2>&1); then
    record fail "$suite" "$desc" "expected the connection to be blocked, but it connected"
  elif echo "$out" | grep -Eq '^(TIMEOUT|REFUSED)'; then
    record pass "$suite" "$desc"
  else
    record fail "$suite" "$desc" "failed, but not because of the network: $out"
  fi
}

summary() {
  echo
  echo "$PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]]
}
