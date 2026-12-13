#!/usr/bin/env bash
# Delete the lab cluster and the users the tutorial added to your kubeconfig.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
kind delete cluster --name tenancy-lab
for u in alice rita; do
  kubectl config delete-context "$u" >/dev/null 2>&1
  kubectl config delete-user "$u" >/dev/null 2>&1
done
rm -rf "$ROOT/.users" "$ROOT/.tutorial-run.sh"
