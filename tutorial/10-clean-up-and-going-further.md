# 10. Clean up and going further

[← 9. Log in with Keycloak and LDAP](09-log-in-with-keycloak-and-ldap.md) · [Back to the start](../README.md)

## Clean up

Delete the cluster, the users' contexts and their keys:

<!-- ci: skip -->
```bash
kind delete cluster --name tenancy-lab
for u in alice rita; do
  kubectl config delete-context "$u"
  kubectl config delete-user "$u"
done
rm -rf .users
```

If you did chapter 9, also remove Keycloak, OpenLDAP, their contexts and the `/etc/hosts` line:

<!-- ci: skip -->
```bash
docker rm -f keycloak openldap
for u in dana sam lee keycloak; do
  kubectl config delete-context "$u"
  kubectl config delete-user "$u"
done
sudo sed -i '/keycloak.lab.local/d' /etc/hosts
rm -rf .sso
```

To start again from scratch, go back to [chapter 1](01-create-the-cluster.md).

## Shortcut: run the whole tutorial at once

Every command in chapters 1 to 9 can be run in one go. This is what CI does on every change, so the tutorial can't drift from what actually works:

<!-- ci: skip -->
```bash
make tutorial   # runs every command in tutorial/, in order, and checks the expected results
make verify     # checks the end state: tenants, namespaces, placement, permissions, vclusters
make down       # deletes the cluster, Keycloak, OpenLDAP and the tutorial's users
```

## Going further

- **Taint the prod nodes.** The node selector keeps dev and test off the prod pool, but a pod outside any tenant (a new add-on, a debug pod) can still land there. A taint on the prod nodes, with a toleration added to prod's namespaces, closes that gap.
- **Move to Capsule's newer API.** Capsule 0.15 deprecates `resourceQuotas`, `limitRanges` and `networkPolicies` on the Tenant in favour of [rules](https://projectcapsule.dev/docs/tenants/rules/) and [TenantReplications](https://projectcapsule.dev/docs/tenants/enforcement/). Try rewriting `capsule/tenants/` with them and run `make tutorial` to check nothing changed.
- **Deploy with ArgoCD.** Turn chapter 5's three Helm installs into one ApplicationSet with a list generator for dev, test and prod.
- **Let developers create their own vclusters.** Instead of the admin, let alice install the vcluster chart into her own namespace, and see what extra rights it needs.
- **Read the reasoning.** [ADR-0009 in the Platform Engineering Handbook](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0009-one-shared-cluster-per-network-with-capsule-tenants.md) weighs this setup against separate clusters, and lists what a shared cluster needs around it (a sandbox cluster, API priority and fairness, HA for the webhooks).

[← 9. Log in with Keycloak and LDAP](09-log-in-with-keycloak-and-ldap.md) · [Back to the start](../README.md)
