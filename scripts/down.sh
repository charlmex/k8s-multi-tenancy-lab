#!/usr/bin/env bash
# Delete the lab cluster, Keycloak and OpenLDAP from chapter 9, and the users
# the tutorial added to your kubeconfig. Leaves /etc/hosts alone.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
kind delete cluster --name tenancy-lab
docker rm -f keycloak openldap >/dev/null 2>&1
for u in alice rita dana sam lee keycloak; do
  kubectl config delete-context "$u" >/dev/null 2>&1
  kubectl config delete-user "$u" >/dev/null 2>&1
done
rm -rf "$ROOT/.users" "$ROOT/.sso" "$ROOT/.tutorial-run.sh"
