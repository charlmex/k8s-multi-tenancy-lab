#!/usr/bin/env bash
# Assertion helpers for tests/verify.sh.
set -uo pipefail

PASS=0
FAIL=0

record() { # status, description, detail
  if [[ $1 == pass ]]; then
    PASS=$((PASS + 1)); echo "  ✅ $2"
    [[ -n ${GITHUB_STEP_SUMMARY:-} ]] && echo "| $2 | ✅ |" >>"$GITHUB_STEP_SUMMARY"
  else
    FAIL=$((FAIL + 1)); echo "  ❌ $2"
    [[ -n ${3:-} ]] && echo "$3" | sed 's/^/     /' | tail -10
    [[ -n ${GITHUB_STEP_SUMMARY:-} ]] && echo "| $2 | ❌ |" >>"$GITHUB_STEP_SUMMARY"
    [[ -n ${GITHUB_ACTIONS:-} ]] && echo "::error title=verify: $2::$(echo "${3:-}" | tail -3 | tr '\n' ' ' | cut -c1-500)"
  fi
  return 0
}

# expect_eq "description" expected actual
expect_eq() {
  if [[ $2 == "$3" ]]; then record pass "$1"; else record fail "$1" "expected '$2', got '$3'"; fi
}

# expect_ok "description" command...
expect_ok() {
  local desc=$1 out; shift
  if out=$("$@" 2>&1); then record pass "$desc"; else record fail "$desc" "$out"; fi
}

# expect_fail "description" command...
expect_fail() {
  local desc=$1 out; shift
  if out=$("$@" 2>&1); then record fail "$desc" "expected this to fail: $out"; else record pass "$desc"; fi
}

# Pool label of the node a pod runs on.
pod_pool() { # namespace pod
  local node
  node=$(kubectl -n "$1" get pod "$2" -o jsonpath='{.spec.nodeName}')
  kubectl get node "$node" -o jsonpath='{.metadata.labels.pool}'
}

summary() {
  echo; echo "$PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]]
}
