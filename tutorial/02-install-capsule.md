# 2. Install Capsule

[← 1. Create the cluster](01-create-the-cluster.md) · [Next: 3. Create the tenants →](03-create-the-tenants.md)

## What Capsule is

Plain Kubernetes has namespaces, but nothing that groups them. If dev has five namespaces, you have to repeat its quota, network policy and RBAC in each one, and someone with cluster rights has to create every namespace.

[Capsule](https://projectcapsule.dev) adds that missing group: a **Tenant**. A tenant has:

- **owners**: users or groups who may create namespaces in it,
- **rules** that Capsule copies into every namespace of the tenant: quotas, limits, network policies, a node selector, role bindings and more.

Capsule enforces this with an operator and admission webhooks. When a tenant owner creates a namespace, the webhook checks that they're allowed to, attaches it to their tenant, and the operator fills it with the tenant's rules.

It's still one cluster: one API server, one set of CRDs, one Kubernetes version. Chapter 7 is about what that means.

## The Helm values

Open [`capsule/values.yaml`](../capsule/values.yaml):

```yaml
manager:
  options:
    forceTenantPrefix: true
    users:
      - kind: Group
        name: projectcapsule.dev
certManager:
  generateCertificates: false
tls:
  enableController: true
```

- **`forceTenantPrefix: true`**: a namespace in tenant `dev` must be called `dev-something`. Names stay unique across tenants, and you can see the environment in every `kubectl get` output.
- **`users`**: Capsule only looks at requests from people in this group. Everyone else, including you as cluster admin, is left alone. In a real cluster this group comes from your identity provider (Keycloak, Entra ID and so on). In chapter 4 you'll put it in the users' certificates.
- **`certManager` and `tls`**: the API server talks to Capsule's webhooks over TLS. These two settings make Capsule create and rotate its own certificate, so you don't need cert-manager.

## Install it

Capsule's chart is published as an OCI image on GitHub's registry, so there's no `helm repo add`:

```bash
helm upgrade --install capsule oci://ghcr.io/projectcapsule/charts/capsule \
  --version 0.15.2 \
  --namespace capsule-system --create-namespace \
  -f capsule/values.yaml \
  --wait --timeout 5m
```

`upgrade --install` installs it the first time and upgrades it if you run the command again. `--wait` returns only when Capsule's pod is ready.

## Check your work

<!-- ci: expect-output Running -->
```bash
kubectl -n capsule-system get pods
```

```console
NAME                                          READY   STATUS      RESTARTS   AGE
capsule-controller-manager-7d56647f5d-25bdh   1/1     Running     0          16s
capsule-crds-lz5pw                            0/1     Completed   0          21s
```

The `capsule-crds` pod is a one-off job that installed Capsule's resource types. `Completed` is what you want.

Capsule added its own resource types (CRDs). There are a dozen. `Tenant` is the one you'll use:

<!-- ci: expect-output tenants -->
```bash
kubectl api-resources --api-group=capsule.clastix.io
```

```console
NAME                    SHORTNAMES        APIVERSION                   NAMESPACED   KIND
capsuleconfigurations                     capsule.clastix.io/v1beta2   false        CapsuleConfiguration
...
tenants                 tnt               capsule.clastix.io/v1beta2   false        Tenant
```

And it registered its webhooks. These now sit in front of every namespace request in the cluster:

```bash
kubectl get validatingwebhookconfigurations,mutatingwebhookconfigurations | grep capsule
```

```console
validatingwebhookconfiguration.admissionregistration.k8s.io/capsule-dynamic-webhook   23         10s
mutatingwebhookconfiguration.admissionregistration.k8s.io/capsule-dynamic-webhook   12         10s
```

The second column is the number of webhooks in each: Capsule checks 23 kinds of request and changes 12.
[← 1. Create the cluster](01-create-the-cluster.md) · [Next: 3. Create the tenants →](03-create-the-tenants.md)
