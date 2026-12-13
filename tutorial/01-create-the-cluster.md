# 1. Create the cluster

[← 0. Prerequisites](00-prerequisites.md) · [Next: 2. Install Capsule →](02-install-capsule.md)

You'll build one cluster that will hold dev, test and prod. It has a control plane and two worker nodes, which act as two **node pools**:

- `pool=prod` runs only production workloads.
- `pool=nonprod` runs dev and test.

Keeping prod on its own nodes means a load test in dev can't take CPU or memory from prod. In a real cluster each pool would be a group of machines. In kind, each pool is one node.

## The cluster config

Open [`kind/cluster.yaml`](../kind/cluster.yaml):

```yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
name: tenancy-lab
kubeadmConfigPatches:
  - |
    kind: ClusterConfiguration
    apiServer:
      extraArgs:
        - name: enable-admission-plugins
          value: NodeRestriction,PodNodeSelector
nodes:
  - role: control-plane
  - role: worker
    labels:
      pool: prod
  - role: worker
    labels:
      pool: nonprod
```

Two things to notice:

1. **The node labels.** `pool: prod` and `pool: nonprod` are ordinary labels. Later, each tenant gets a node selector on these labels.
2. **The `PodNodeSelector` admission plugin.** Capsule pins a tenant to a node pool by writing an annotation, `scheduler.alpha.kubernetes.io/node-selector`, on each of the tenant's namespaces. Kubernetes only acts on that annotation when this plugin is on: it then adds the node selector to every pod created in the namespace. Without the plugin, the annotation does nothing.

## Create it

```bash
kind create cluster --config kind/cluster.yaml --wait 2m
```

This takes a minute or two. `--wait 2m` makes kind wait for the control plane. kind sets your kubectl context to the new cluster, `kind-tenancy-lab`. That context is you, the **cluster admin**, for the rest of the tutorial.

## Check your work

Wait until all three nodes are Ready:

```bash
kubectl wait --for=condition=Ready nodes --all --timeout=120s
```

Then list them with their pool label:

<!-- ci: expect-output nonprod -->
```bash
kubectl get nodes -L pool
```

```console
NAME                        STATUS   ROLES           AGE   VERSION   POOL
tenancy-lab-control-plane   Ready    control-plane   30s   v1.37.0
tenancy-lab-worker          Ready    <none>          15s   v1.37.0   prod
tenancy-lab-worker2         Ready    <none>          15s   v1.37.0   nonprod
```

Which worker gets which label can differ on your machine. What matters is that you have one `prod` and one `nonprod` node.

Check that the admission plugin is on:

<!-- ci: expect-output PodNodeSelector -->
```bash
kubectl -n kube-system get pod -l component=kube-apiserver \
  -o jsonpath='{.items[0].spec.containers[0].command}' | tr ',' '\n' | grep -A1 admission
```

```console
"--enable-admission-plugins=NodeRestriction
PodNodeSelector"]
```

`PodNodeSelector` is in the list.

[← 0. Prerequisites](00-prerequisites.md) · [Next: 2. Install Capsule →](02-install-capsule.md)
