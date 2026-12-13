# 7. What a tenant can't isolate

[← 6. Quotas and network policies](06-quotas-and-network-policies.md) · [Next: 8. Experiments in a virtual cluster →](08-experiments-in-a-virtual-cluster.md)

A dev *cluster* is often more than a place to run dev workloads. It's also where you try things: a new operator, a CRD upgrade, a different ingress controller, a Kubernetes upgrade. If it breaks, only dev breaks.

Those experiments almost always change something **cluster-scoped**. Cluster-scoped resources don't live in a namespace, so a tenant can't contain them:

| Cluster-scoped | Why it matters |
|---|---|
| CustomResourceDefinitions (CRDs) | One version per cluster. Upgrading an operator's CRDs for dev upgrades them for prod. |
| Admission webhooks | Every API request in the cluster can pass through them. A broken one can block everyone. |
| ClusterRoles, StorageClasses, IngressClasses, PriorityClasses | Shared by every tenant. |
| The API server, CNI, node agents, the Kubernetes version | One of each, for all tenants. |

This chapter shows two of them going wrong.

## A developer can't try an operator alone

alice wants to try an operator in dev. The first thing an operator installs is its CRDs, and she isn't allowed to:

<!-- ci: expect-fail ^no -->
```bash
kubectl --context alice auth can-i create customresourcedefinitions
```

<!-- ci: expect-fail ^no -->
```bash
kubectl --context alice auth can-i create validatingwebhookconfigurations
```

That's the right answer. If tenant owners could install CRDs, they could change the API for every other tenant. So an experiment with an operator now needs a cluster admin.

## A CRD "for dev" is a CRD for prod

You, as admin, install the CRD for alice's experiment. [`manifests/widget-crd.yaml`](../manifests/widget-crd.yaml) is a stand-in for any operator's CRD:

```bash
kubectl apply -f manifests/widget-crd.yaml
kubectl wait crd/widgets.lab.example.com --for=condition=Established --timeout=60s
```

It was meant for dev, but every user in the cluster now sees the new API, rita in prod included:

<!-- ci: expect-output Widget -->
```bash
kubectl --context rita get --raw /apis/lab.example.com/v1
```

```console
{"kind":"APIResourceList","apiVersion":"v1","groupVersion":"lab.example.com/v1","resources":[{"name":"widgets","singularName":"widget","namespaced":true,"kind":"Widget",...}]}
```

Harmless for a toy CRD. With a real operator, upgrading its CRDs to try a new version in dev changes them for prod's instances too. If the new version drops a field, prod breaks.

## A broken webhook from dev blocks prod

Operators often install admission webhooks. A webhook with `failurePolicy: Fail` blocks every matching request when its service doesn't answer, for example while the operator is crash-looping or half-installed.

First, rita can deploy to prod:

```bash
kubectl --context rita -n prod-apps create configmap before-webhook
```

Now an experiment in dev leaves behind a broken webhook. [`manifests/broken-webhook.yaml`](../manifests/broken-webhook.yaml) points at a service that doesn't exist, and it's fail-closed for ConfigMaps:

```bash
kubectl apply -f manifests/broken-webhook.yaml
sleep 3
```

rita tries the same thing in prod:

<!-- ci: expect-fail failed calling webhook -->
```bash
kubectl --context rita -n prod-apps create configmap during-webhook
```

```console
error: failed to create configmap: Internal error occurred: failed calling webhook "configmaps.broken-experiment.lab.example.com": failed to call webhook: Post "https://does-not-exist.default.svc:443/validate?timeout=3s": service "does-not-exist" not found
```

A dev experiment just blocked a prod deploy. Real webhooks usually cover Pods or Deployments, not only ConfigMaps. Remove it, and prod works again:

```bash
kubectl delete -f manifests/broken-webhook.yaml
sleep 3
kubectl --context rita -n prod-apps create configmap after-webhook
```

Clean up the CRD as well, so chapter 8 starts from a host without it:

```bash
kubectl delete -f manifests/widget-crd.yaml
```

## So what now?

On a shared cluster, a Capsule tenant gives dev everything it needs to *run*, but it isn't a safe place to *experiment* with cluster-wide things. You have two options:

1. **A small sandbox cluster** built the same way as the real one, where cluster-wide changes are tried first.
2. **A virtual cluster** inside the dev tenant, which gives an experiment its own API server, its own CRDs and its own webhooks.

The next chapter does option 2.

[← 6. Quotas and network policies](06-quotas-and-network-policies.md) · [Next: 8. Experiments in a virtual cluster →](08-experiments-in-a-virtual-cluster.md)
