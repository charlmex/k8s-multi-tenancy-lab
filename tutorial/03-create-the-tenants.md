# 3. Create the tenants

[← 2. Install Capsule](02-install-capsule.md) · [Next: 4. Add users and namespaces →](04-users-and-namespaces.md)

Each environment becomes a tenant: `dev`, `test` and `prod`. You, the cluster admin, create the tenants. From then on, the teams create their own namespaces inside them.

## Who's who

Two people use this cluster. You'll create them in chapter 4.

| Person | Groups | What they should be able to do |
|---|---|---|
| **alice**, developer | `projectcapsule.dev`, `app-team` | Own dev and test: create namespaces, deploy, delete. Read prod, but not change it. |
| **rita**, release manager | `projectcapsule.dev`, `release-managers` | Own prod. No access to dev or test. |

In a real company, prod changes usually come from a pipeline such as ArgoCD rather than a person. rita stands in for that pipeline.

## The dev tenant, line by line

Open [`capsule/tenants/dev.yaml`](../capsule/tenants/dev.yaml):

```yaml
apiVersion: capsule.clastix.io/v1beta2
kind: Tenant
metadata:
  name: dev
spec:
  owners:
    - kind: Group
      name: app-team
```

**Owners.** Everyone in the `app-team` group owns this tenant. Capsule gives owners the `admin` role in every namespace of the tenant, plus the right to create and delete namespaces in it. Owners are usually groups, so people join and leave a team in your identity provider, not in Kubernetes.

```yaml
  namespaceOptions:
    quota: 5
```

**Namespace quota.** The owners may create at most 5 namespaces in dev. This stops a tenant from filling the cluster with forgotten namespaces.

```yaml
  nodeSelector:
    pool: nonprod
```

**Node pool.** Capsule puts `pool=nonprod` on every dev namespace as the node selector annotation from chapter 1. Every dev pod lands on the nonprod node, whatever its own spec says.

```yaml
  resourceQuotas:
    scope: Tenant
    items:
      - hard:
          requests.cpu: "4"
          requests.memory: 6Gi
          pods: "40"
```

**Resource quota.** A budget for the whole tenant. With `scope: Tenant`, Capsule adds up the usage of *all* dev namespaces, so a team can't get more resources by creating more namespaces. A plain Kubernetes ResourceQuota only covers one namespace.

```yaml
  limitRanges:
    items:
      - limits:
          - type: Container
            defaultRequest:
              cpu: 10m
              memory: 32Mi
            default:
              cpu: 500m
              memory: 256Mi
```

**Default limits.** A quota on `requests.cpu` means every pod has to say how much CPU it requests, or it's rejected. This LimitRange fills in defaults for containers that don't, so a quick `kubectl run` still works and still counts against the budget.

```yaml
  networkPolicies:
    items:
      - podSelector: {}
        policyTypes: [Ingress]
        ingress:
          - from:
              - namespaceSelector:
                  matchLabels:
                    capsule.clastix.io/tenant: dev
```

**Network policy.** Copied into every dev namespace. It allows incoming traffic only from namespaces labelled `capsule.clastix.io/tenant: dev`. Capsule puts that label on each namespace of the tenant, and owners can't change it. So dev pods can talk to each other across dev namespaces, and traffic from test or prod is dropped.

## How test and prod differ

The three files have the same shape. Only these values change:

| | dev | test | prod |
|---|---|---|---|
| Owners | `app-team` | `app-team` | `release-managers` |
| Extra access | | | `app-team` gets `view` |
| Namespace quota | 5 | 3 | 3 |
| Node pool | nonprod | nonprod | prod |
| CPU / memory / pods | 4 / 6Gi / 40 | 2 / 2Gi / 20 | 4 / 4Gi / 40 |

The prod tenant has one extra block, which gives developers read-only access to prod:

```yaml
  additionalRoleBindings:
    - clusterRoleName: view
      subjects:
        - apiGroup: rbac.authorization.k8s.io
          kind: Group
          name: app-team
```

## Create them

The first time, Capsule's webhook may still be starting, and `kubectl apply` can fail with a "connection refused" from the webhook. The loop below simply tries again:

```bash
until kubectl apply -f capsule/tenants/; do
  echo "Capsule's webhook isn't ready yet, retrying in 5 seconds"; sleep 5
done
```

```console
Warning: The field `resourceQuotas` is deprecated and will be removed in a future release. Please migrate to rules quotas. ...
Warning: The field `limitRanges` is deprecated and will be removed in a future release. Please migrate to TenantReplications. ...
tenant.capsule.clastix.io/dev created
Warning: The field `networkPolicies` is deprecated and will be removed in a future release. Please migrate to TenantReplications. ...
tenant.capsule.clastix.io/prod created
tenant.capsule.clastix.io/test created
```

About the warnings: Capsule 0.15 is moving these to newer resources (rules and TenantReplications). The old fields still work and are much easier to read, so this tutorial uses them. The [Going further](10-clean-up-and-going-further.md#going-further) section links to the new way.

## Check your work

Wait until Capsule has processed all three:

```bash
kubectl wait tenant --all --for=jsonpath='{.status.state}'=Active --timeout=120s
```

<!-- ci: expect-output nonprod -->
```bash
kubectl get tenants
```

```console
NAME   STATE    NAMESPACE QUOTA   NAMESPACE COUNT   NODE SELECTOR        READY   STATUS       AGE
dev    Active   5                 0                 {"pool":"nonprod"}   True    reconciled   5s
prod   Active   3                 0                 {"pool":"prod"}      True    reconciled   5s
test   Active   3                 0                 {"pool":"nonprod"}   True    reconciled   5s
```

No tenant has a namespace yet. That's the owners' job, in the next chapter.

[← 2. Install Capsule](02-install-capsule.md) · [Next: 4. Add users and namespaces →](04-users-and-namespaces.md)
