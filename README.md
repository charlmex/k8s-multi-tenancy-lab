# k8s-multi-tenancy-lab

[![tutorial](https://github.com/charlmex/k8s-multi-tenancy-lab/actions/workflows/tutorial.yaml/badge.svg)](https://github.com/charlmex/k8s-multi-tenancy-lab/actions/workflows/tutorial.yaml)

**A step-by-step tutorial: run dev, test and prod on one Kubernetes cluster with Capsule tenants, deploy to them as different team members, and find out what a tenant can't isolate and how vcluster fills the gap.**

You type every command yourself and see why it's there. Nothing is hidden in a setup script. Every chapter ends with a "check your work" step that shows what you should see.

## Motivation

A common way to cut cluster sprawl is to run one large cluster and create dev, test and prod as tenants instead of separate clusters. That saves a lot of maintenance, but separate dev clusters were also a safe place to try out new tools, operators and upgrades. This lab tests that trade-off on kind. It shows what Capsule tenants really isolate, what still leaks through cluster-wide resources like CRDs and webhooks, and how vcluster gives experiments a safe place inside a shared cluster.

## What you'll build

```mermaid
flowchart TB
  subgraph cluster["One kind cluster"]
    direction TB
    subgraph np["node pool: nonprod"]
      subgraph dev["tenant dev (owner: alice's team)"]
        devapps["dev-apps<br/>echo, hello chart"]
        expa["dev-exp-a<br/>virtual cluster"]
        expb["dev-exp-b<br/>virtual cluster"]
      end
      subgraph test["tenant test (owner: alice's team)"]
        testapps["test-apps<br/>echo, hello chart"]
      end
    end
    subgraph pp["node pool: prod"]
      subgraph prod["tenant prod (owner: rita, alice read-only)"]
        prodapps["prod-apps<br/>echo, hello chart"]
      end
    end
  end
```

Two people use the cluster: **alice**, a developer who owns dev and test, and **rita**, a release manager who owns prod. You create both, and then work as each of them.

## Who it's for

You know what a pod, a deployment and a namespace are, and you've used `kubectl` and a little Helm. You don't need to know Capsule or vcluster. If you've wondered how several teams or environments can safely share one cluster, this is for you.

It takes about an hour and a half, and needs a Linux machine or WSL2 with about 8 GB of free memory.

## Chapters

| | Chapter | You'll learn |
|---|---|---|
| 0 | [Prerequisites](tutorial/00-prerequisites.md) | Tools, memory, and two WSL2 settings that save you an afternoon |
| 1 | [Create the cluster](tutorial/01-create-the-cluster.md) | A kind cluster with a prod and a nonprod node pool, and the admission plugin that pins pods to a pool |
| 2 | [Install Capsule](tutorial/02-install-capsule.md) | What a tenant is, and how Capsule enforces it |
| 3 | [Create the tenants](tutorial/03-create-the-tenants.md) | dev, test and prod, line by line: owners, namespace quota, node pool, resource quota, default limits, network policy |
| 4 | [Add users and namespaces](tutorial/04-users-and-namespaces.md) | Users from client certificates, kubectl contexts, and teams creating their own namespaces (and being stopped) |
| 5 | [Deploy applications](tutorial/05-deploy-applications.md) | Deploying with kubectl, then one Helm chart with `values-dev`, `values-test` and `values-prod` |
| 6 | [Quotas and network policies](tutorial/06-quotas-and-network-policies.md) | A tenant-wide budget, and traffic allowed inside a tenant but not between them |
| 7 | [What a tenant can't isolate](tutorial/07-what-a-tenant-cannot-isolate.md) | A CRD and a broken webhook from a dev experiment reaching prod |
| 8 | [Experiments in a virtual cluster](tutorial/08-experiments-in-a-virtual-cluster.md) | vcluster inside the dev tenant: its own CRDs and webhooks, the tenant's rules still applied |
| 9 | [Log in with Keycloak and LDAP](tutorial/09-log-in-with-keycloak-and-ldap.md) (optional) | Teams that already exist as LDAP groups own tenants through Keycloak and OIDC. Adding someone to the group gives access, removing them takes it away |
| 10 | [Clean up and going further](tutorial/10-clean-up-and-going-further.md) | Tearing down, and ideas to take it further |

[Start with chapter 0 →](tutorial/00-prerequisites.md)

## The tutorial is tested

CI runs every command from chapters 1 to 9, exactly as written, on a fresh cluster on every change, and checks the results each chapter says you should see. If a chapter stops working, the badge at the top turns red.

You can use the same thing as a shortcut, or to check your own work:

```bash
make tutorial   # run every chapter's commands in order
make verify     # check the end state
make down       # delete the cluster, Keycloak, OpenLDAP and the tutorial's users
```

## Repository layout

| Path | What's in it |
|---|---|
| [`tutorial/`](tutorial/) | The chapters |
| [`kind/cluster.yaml`](kind/cluster.yaml) | The cluster: control plane and two node pools |
| [`capsule/`](capsule/) | Capsule's Helm values and the three tenants |
| [`apps/echo.yaml`](apps/echo.yaml) | A small server and client for chapters 5 and 6 |
| [`charts/hello/`](charts/hello/) | The sample Helm chart with a values file per environment |
| [`manifests/`](manifests/) | A sample CRD and a broken webhook for chapters 7 and 8 |
| [`virtual-clusters/values.yaml`](virtual-clusters/values.yaml) | Helm values for the virtual clusters |
| [`scripts/run-tutorial.sh`](scripts/run-tutorial.sh), [`tests/verify.sh`](tests/verify.sh) | What `make tutorial` and `make verify` run |

## Related

[ADR-0009 in the Platform Engineering Handbook](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0009-one-shared-cluster-per-network-with-capsule-tenants.md) explains the reasoning behind this setup: when one shared cluster with tenants is a good idea, and what it needs around it.

Want the finished platform rather than building it step by step? [k8s-platform-bootstrap](https://github.com/charlmex/k8s-platform-bootstrap) brings up a ready-made cluster with GitOps, SSO, policy, observability and backups in one command, and its [How it's built](https://github.com/charlmex/k8s-platform-bootstrap/blob/main/docs/how-its-built.md) guide explains each piece.
