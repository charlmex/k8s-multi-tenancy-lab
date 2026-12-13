# 8. Experiments in a virtual cluster

[← 7. What a tenant can't isolate](07-what-a-tenant-cannot-isolate.md) · [Next: 9. Log in with Keycloak and LDAP →](09-log-in-with-keycloak-and-ldap.md)

## What vcluster is

[vcluster](https://www.vcluster.com) runs a whole Kubernetes control plane (API server, controller manager, data store) as a pod inside one namespace of a host cluster. To kubectl it looks like a separate cluster. Anything you create in it, CRDs and webhooks included, exists only in its own API server.

Pods are different. A virtual cluster has no nodes of its own, so its **syncer** copies each pod into the host namespace, where the host's nodes run it. That's the part that makes it fit with Capsule: those pods are in a dev namespace, so the dev tenant's node pool, quota and network policy still apply.

```text
host cluster
└── tenant dev
    └── namespace dev-exp-a
        ├── exp-a control plane (pod): its own API server, CRDs, webhooks
        └── pods synced from exp-a → run on the nonprod pool, count against dev's quota
```

## Create two experiment namespaces

alice creates one namespace per experiment in her dev tenant:

```bash
kubectl --context alice create namespace dev-exp-a
kubectl --context alice create namespace dev-exp-b
```

## Install the virtual clusters

The vcluster chart creates a Role, a ServiceAccount and the control plane in the namespace. In this tutorial you install it as admin, the way a platform team would hand out experiment environments on request.

[`virtual-clusters/values.yaml`](../virtual-clusters/values.yaml) keeps it small:

```yaml
controlPlane:
  statefulSet:
    image:
      repository: loft-sh/vcluster-oss   # the open-source build
    persistence:
      volumeClaim:
        enabled: false                   # experiments are throwaway: no disk
```

Install one virtual cluster per namespace:

```bash
for vc in exp-a exp-b; do
  helm upgrade --install "$vc" vcluster --repo https://charts.loft.sh --version 0.38.0 \
    -n "dev-$vc" -f virtual-clusters/values.yaml
done
```

Wait for both control planes, and for the Secret that holds each one's kubeconfig:

```bash
for vc in exp-a exp-b; do
  kubectl -n "dev-$vc" rollout status deployment/"$vc" --timeout=300s
  kubectl -n "dev-$vc" wait --for=create secret/"vc-$vc" --timeout=120s
done
```

## Connect to them

Each virtual API server is a Service in its namespace. Forward a local port to each one, and write a kubeconfig that points at that port. The vcluster CLI can do this with `vcluster connect`. Doing it by hand shows that it's just a Service and a Secret:

```bash
connect() { # name local-port
  kubectl -n "dev-$1" port-forward "svc/$1" "$2:443" >/dev/null &
  kubectl -n "dev-$1" get secret "vc-$1" -o jsonpath='{.data.config}' | base64 -d \
    | sed "s#server: https://[^ ]*#server: https://localhost:$2#" > ".users/$1.kubeconfig"
}
connect exp-a 11443; PF_A=$!
connect exp-b 12443; PF_B=$!

# Two shortcuts: va runs kubectl against exp-a, vb against exp-b
va() { kubectl --kubeconfig .users/exp-a.kubeconfig "$@"; }
vb() { kubectl --kubeconfig .users/exp-b.kubeconfig "$@"; }

until va get --raw /readyz >/dev/null 2>&1 && vb get --raw /readyz >/dev/null 2>&1; do sleep 2; done
```

Each one is an empty cluster of its own:

<!-- ci: expect-output default -->
```bash
va get namespaces
```

```console
NAME              STATUS   AGE
default           Active   17s
kube-node-lease   Active   17s
kube-public       Active   17s
kube-system       Active   17s
```

There's no `dev-apps`, no `prod-apps` and no Capsule in here. This is alice's experiment's own API.

## The CRD stays inside the experiment

Install the same CRD as in chapter 7, but in exp-a:

```bash
va apply -f manifests/widget-crd.yaml
va wait crd/widgets.lab.example.com --for=condition=Established --timeout=60s
va apply -f manifests/widget.yaml
```

<!-- ci: expect-output first -->
```bash
va get widgets
```

```console
NAME    AGE
first   0s
```

The host cluster doesn't have it:

<!-- ci: expect-fail not ?found -->
```bash
kubectl get crd widgets.lab.example.com
```

```console
Error from server (NotFound): customresourcedefinitions.apiextensions.k8s.io "widgets.lab.example.com" not found
```

And neither does the other experiment:

<!-- ci: expect-fail not ?found -->
```bash
vb get crd widgets.lab.example.com
```

## The broken webhook only breaks its own experiment

Install the broken webhook from chapter 7 into exp-a:

```bash
va apply -f manifests/broken-webhook.yaml
sleep 3
```

exp-a is blocked:

<!-- ci: expect-fail failed calling webhook -->
```bash
va -n default create configmap blocked
```

Everything else works: the other experiment, prod and dev on the host.

```bash
vb -n default create configmap fine
kubectl --context rita  -n prod-apps create configmap fine
kubectl --context alice -n dev-apps  create configmap fine
```

## The experiment is still inside the dev tenant

Run the echo app inside exp-a:

```bash
va -n default apply -f apps/echo.yaml
va -n default wait pod --all --for=condition=Ready --timeout=180s
```

On the host, those pods show up in `dev-exp-a`, renamed by the syncer to `<name>-x-<virtual namespace>-x-<virtual cluster>`. `exp-a-...` is the virtual cluster's own control plane:

<!-- ci: expect-output client-x-default-x-exp-a -->
```bash
kubectl -n dev-exp-a get pods
```

```console
NAME                                            READY   STATUS    RESTARTS   AGE
client-x-default-x-exp-a                        1/1     Running   0          10s
coredns-df8c87f55-j6zpg-x-kube-system-x-exp-a   1/1     Running   0          22s
echo-x-default-x-exp-a                          1/1     Running   0          11s
exp-a-687b7dc855-ch75l                          1/1     Running   0          58s
```

They got the dev tenant's node selector, so they run on the nonprod pool:

<!-- ci: expect-output nonprod -->
```bash
kubectl -n dev-exp-a get pod client-x-default-x-exp-a -o jsonpath='{.spec.nodeSelector}{"\n"}'
```

They count against the dev tenant's quota:

<!-- ci: expect-output requests.memory -->
```bash
kubectl -n dev-exp-a get resourcequota
```

```console
NAME            REQUEST                                                               LIMIT   AGE
capsule-dev-0   pods: 4/35, requests.cpu: 240m/3750m, requests.memory: 384Mi/5744Mi           63s
```

The limits are lower than dev's totals because this is the share left after what `dev-apps` already uses. It's one budget for the whole tenant.

And the dev network policy keeps them away from prod. The virtual cluster can't resolve `echo.prod-apps` (that namespace doesn't exist in it), so use the prod service's IP:

<!-- ci: expect-fail ^(TIMEOUT|REFUSED) -->
```bash
PROD_IP=$(kubectl -n prod-apps get svc echo -o jsonpath='{.spec.clusterIP}')
va -n default exec client -- /agnhost connect "$PROD_IP:8080" --timeout=3s
```

```console
TIMEOUT
command terminated with exit code 1
```

Stop the port-forwards:

```bash
kill $PF_A $PF_B 2>/dev/null || true
```

## What vcluster doesn't isolate

A virtual cluster has its own control plane, but it shares the host's nodes. That means it can't help with anything that runs on the nodes or is the nodes:

- a CNI, CSI driver or ingress controller,
- a privileged DaemonSet, such as a monitoring or security agent,
- a Kubernetes upgrade of the host, or a node OS change.

Those still need a real cluster to try them on: a small sandbox built the same way as the shared one.

[← 7. What a tenant can't isolate](07-what-a-tenant-cannot-isolate.md) · [Next: 9. Log in with Keycloak and LDAP →](09-log-in-with-keycloak-and-ldap.md)
