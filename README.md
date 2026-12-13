# k8s-multi-tenancy-lab

[![isolation](https://github.com/charlmex/k8s-multi-tenancy-lab/actions/workflows/isolation.yaml/badge.svg)](https://github.com/charlmex/k8s-multi-tenancy-lab/actions/workflows/isolation.yaml)

**Can dev, test and prod share one Kubernetes cluster? What does Capsule isolate, what doesn't it, and where does vcluster fill the gap?**

This lab answers that with a kind cluster and a set of checks that run in CI on every change. Each check is a claim about isolation, and CI fails if the claim stops being true.

It backs [ADR-0009](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0009-one-shared-cluster-per-network-with-capsule-tenants.md) in the [Platform Engineering Handbook](https://github.com/charlmex/platform-engineering-handbook), which explains the reasoning.

## The question

Picture a platform with dev, test and prod as separate clusters, in two separate networks. That's six clusters to upgrade, patch and watch. A common way to cut that is one big cluster per network, with [Capsule](https://projectcapsule.dev) tenants for dev, test and prod.

That cuts the work. But a dev cluster is often also the place to try a new operator, a CRD or an upgrade without fear of breaking anything. On a shared cluster, is a Capsule tenant still that place?

## What the lab builds

```mermaid
flowchart TB
  subgraph cluster["One kind cluster (the 'big cluster' in one network)"]
    direction TB
    subgraph np["node pool: nonprod"]
      subgraph dev["Capsule tenant: dev (owner: app-team)"]
        devapps["dev-apps"]
        subgraph expa["dev-exp-a"]
          vca["vcluster exp-a<br/>own API server, own CRDs"]
        end
        subgraph expb["dev-exp-b"]
          vcb["vcluster exp-b"]
        end
      end
      subgraph test["Capsule tenant: test (owner: app-team)"]
        testapps["test-apps"]
      end
    end
    subgraph pp["node pool: prod"]
      subgraph prod["Capsule tenant: prod (owner: release-managers, app-team read-only)"]
        prodapps["prod-apps"]
      end
    end
    shared["Shared by everything: CRDs, admission webhooks, CNI, Kubernetes version, API server"]
  end
```

| Piece | Where |
|---|---|
| kind cluster: control plane plus a `prod` and a `nonprod` node pool | [`kind/cluster.yaml`](kind/cluster.yaml) |
| Capsule, with tenant name prefixes enforced | [`capsule/values.yaml`](capsule/values.yaml) |
| Tenants `dev`, `test`, `prod`: owners, namespace quota, node pool, resource quota, default limits, network policy | [`capsule/tenants/`](capsule/tenants/) |
| Two vclusters inside the dev tenant | [`vcluster/vcluster.yaml`](vcluster/vcluster.yaml) |
| A stand-in "operator" (a CRD) and a broken admission webhook | [`manifests/`](manifests/) |
| The checks | [`tests/`](tests/) |

Two people use it. `alice` is a developer: owner of the dev and test tenants and read-only in prod. `rita` is a release manager and owns prod. The tests impersonate them with `kubectl --as`, the way an SSO group would reach the cluster.

## What CI proves

### 1. Capsule does tenant isolation well ([`01-capsule-tenants.sh`](tests/01-capsule-tenants.sh))

- Developers create their own namespaces, but only in their own tenant, only with the tenant prefix (`dev-*`), and only up to the tenant's namespace quota.
- RBAC follows the tenant: alice can deploy to dev, read prod and not change it. rita has nothing in dev.
- Every pod in dev and test lands on the `nonprod` pool, and every pod in prod on the `prod` pool. A tenant can't opt out.
- Traffic between tenants is dropped: test can't reach dev, dev can't reach prod.
- A pod asking for more memory than the whole tenant's budget is rejected.

### 2. Capsule can't contain anything cluster-scoped ([`02-shared-cluster-limits.sh`](tests/02-shared-cluster-limits.sh))

These checks pass when the weakness shows up.

- A developer can't install a CRD or a webhook, so "trying an operator in dev" needs an admin.
- When an admin installs a CRD for a dev experiment, prod gets it too.
- A broken, fail-closed admission webhook from a dev experiment blocks deploys in prod until someone removes it.

### 3. vcluster gives experiments their own control plane ([`03-vcluster.sh`](tests/03-vcluster.sh))

Two virtual clusters, `exp-a` and `exp-b`, run inside the dev tenant.

- A CRD installed in exp-a exists only in exp-a. The host cluster and exp-b never see it.
- The same broken webhook, installed in exp-a, only breaks exp-a. exp-b, dev and prod keep working.
- The experiment is still inside the dev tenant: its pods run on the nonprod pool, count against dev's quota, and can't reach prod.

The job summary of each CI run has the full table of results.

## What vcluster does not isolate

vcluster virtualises the control plane, not the nodes. Its pods run on the host's nodes, with the host's CNI, CSI, kernel and container runtime. So it does not give you a place to test:

- a CNI, CSI driver or ingress controller that runs on the nodes,
- a host Kubernetes upgrade or a node OS change,
- anything that needs a privileged DaemonSet.

Those still need a small sandbox cluster built the same way as the real one. The ADR covers that.

## Run it locally

You need Docker, [kind](https://kind.sigs.k8s.io), kubectl and Helm 3.8 or later. It runs three kind nodes and two vclusters, so give Docker a few GB of memory.

```bash
make up     # kind cluster, Capsule, tenants
make test   # every check, including the two vclusters
make down
```

Versions are pinned in [`scripts/versions.env`](scripts/versions.env).

Notes:

- kind's default CNI (kindnet) enforces NetworkPolicy since kind v0.24, so no extra CNI is needed.
- The API server enables the `PodNodeSelector` admission plugin. Capsule writes a tenant's node selector as a namespace annotation, and only that plugin turns it into a pod node selector.
- The tenant spec uses Capsule's `resourceQuotas`, `limitRanges` and `networkPolicies` fields. Capsule 0.15 marks them as deprecated in favour of its newer rules and replications, but they still work and are the easiest to read. Moving to the new API is a follow-up.

## Motivation

A common way to cut cluster sprawl is to run one large cluster and create dev, test and prod as tenants instead of separate clusters. That saves a lot of maintenance, but separate dev clusters were also a safe place to try out new tools, operators and upgrades. This lab tests that trade-off on kind. It shows what Capsule tenants really isolate, what still leaks through cluster-wide resources like CRDs and webhooks, and how vcluster gives experiments a safe place inside a shared cluster.
