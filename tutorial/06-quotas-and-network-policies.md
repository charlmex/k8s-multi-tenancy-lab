# 6. Quotas and network policies

[← 5. Deploy applications](05-deploy-applications.md) · [Next: 7. What a tenant can't isolate →](07-what-a-tenant-cannot-isolate.md)

Chapter 3 gave every tenant a budget and a network policy. Now test them.

## The tenant's resource budget

The dev tenant may request 6Gi of memory in total. alice asks for a pod with 8Gi:

<!-- ci: expect-fail quota -->
```bash
kubectl --context alice -n dev-apps run greedy --image=registry.k8s.io/pause:3.10 \
  --overrides='{"spec":{"containers":[{"name":"greedy","image":"registry.k8s.io/pause:3.10","resources":{"requests":{"memory":"8Gi"},"limits":{"memory":"8Gi"}}}]}}'
```

```console
Error from server (Forbidden): pods "greedy" is forbidden: exceeded quota: capsule-dev-0, requested: requests.memory=8Gi, used: requests.memory=80Mi, limited: requests.memory=6Gi
```

The pod is refused when it's created, not left pending. This is what keeps a dev load test from eating the resources prod needs.

## Traffic between tenants

The network policy in each namespace only lets in traffic from the same tenant. The `client` pod from chapter 5 can try to open a TCP connection with `agnhost connect`. It prints nothing on success, and `TIMEOUT` or `REFUSED` when the connection is blocked.

**Inside a tenant, traffic is allowed.** dev to dev:

```bash
for i in 1 2 3 4 5; do
  kubectl --context alice -n dev-apps exec client -- /agnhost connect echo.dev-apps:8080 --timeout=3s && break
  sleep 3
done && echo "dev → dev: connected"
```

The loop retries a few times, because a network policy for a new pod can take a few seconds to take effect on the node. prod to prod:

```bash
for i in 1 2 3 4 5; do
  kubectl --context rita -n prod-apps exec client -- /agnhost connect echo.prod-apps:8080 --timeout=3s && break
  sleep 3
done && echo "prod → prod: connected"
```

**Between tenants, traffic is blocked.** test to dev:

<!-- ci: expect-fail ^(TIMEOUT|REFUSED) -->
```bash
kubectl --context alice -n test-apps exec client -- /agnhost connect echo.dev-apps:8080 --timeout=3s
```

```console
TIMEOUT
command terminated with exit code 1
```

dev to prod:

<!-- ci: expect-fail ^(TIMEOUT|REFUSED) -->
```bash
kubectl --context alice -n dev-apps exec client -- /agnhost connect echo.prod-apps:8080 --timeout=3s
```

alice owns both dev and test, but they're separate tenants, so the policy still keeps them apart. If you want dev and test to reach each other, add the other tenant's label to the policy's `from` list.

## Recap: what the tenants gave you

| | How |
|---|---|
| Teams create their own namespaces, only in their tenant, with a name prefix and a limit | Tenant owners, `forceTenantPrefix`, `namespaceOptions.quota` |
| RBAC per environment | Owners get `admin`, prod gets an extra `view` binding |
| Prod on its own nodes | `nodeSelector` and the `PodNodeSelector` plugin |
| One resource budget per environment | `resourceQuotas` with `scope: Tenant`, plus default limits |
| No traffic between environments | `networkPolicies` on the tenant label |

That covers what dev, test and prod need to **run** side by side. The next chapter is about what a tenant can't do.

[← 5. Deploy applications](05-deploy-applications.md) · [Next: 7. What a tenant can't isolate →](07-what-a-tenant-cannot-isolate.md)
