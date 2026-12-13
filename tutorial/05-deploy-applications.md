# 5. Deploy applications

[← 4. Add users and namespaces](04-users-and-namespaces.md) · [Next: 6. Quotas and network policies →](06-quotas-and-network-policies.md)

Each person now deploys into their own namespaces, first with plain `kubectl`, then with a Helm chart that has a values file per environment.

## With kubectl

[`apps/echo.yaml`](../apps/echo.yaml) has two small pods: `echo`, which answers on port 8080, and `client`, which you'll use in chapter 6 to test connections. alice deploys it to dev and test, and rita to prod:

```bash
kubectl --context alice -n dev-apps  apply -f apps/echo.yaml
kubectl --context alice -n test-apps apply -f apps/echo.yaml
kubectl --context rita  -n prod-apps apply -f apps/echo.yaml
```

Wait for them to start. The first time, the node has to pull the image:

```bash
kubectl --context alice -n dev-apps  wait pod --all --for=condition=Ready --timeout=180s
kubectl --context alice -n test-apps wait pod --all --for=condition=Ready --timeout=180s
kubectl --context rita  -n prod-apps wait pod --all --for=condition=Ready --timeout=180s
```

### Check your work: the node pools

The manifest has no node selector. Look at the pod Kubernetes actually stored:

<!-- ci: expect-output nonprod -->
```bash
kubectl --context alice -n dev-apps get pod echo -o jsonpath='{.spec.nodeSelector}{"\n"}'
```

```console
{"pool":"nonprod"}
```

The `PodNodeSelector` plugin added it from the namespace annotation that Capsule set. Now see where every pod landed (as admin, so you can see all namespaces):

<!-- ci: expect-output prod-apps -->
```bash
kubectl get pods -A -l app=echo -o custom-columns=NAMESPACE:.metadata.namespace,POD:.metadata.name,NODE:.spec.nodeName
```

```console
NAMESPACE   POD    NODE
dev-apps    echo   tenancy-lab-worker2
prod-apps   echo   tenancy-lab-worker
test-apps   echo   tenancy-lab-worker2
```

Compare with `kubectl get nodes -L pool` from chapter 1: dev and test are on the nonprod node, prod is on the prod node.

rita can't deploy into dev, and alice can't deploy into prod:

<!-- ci: expect-fail forbidden -->
```bash
kubectl --context rita -n dev-apps apply -f apps/echo.yaml
```

<!-- ci: expect-fail forbidden -->
```bash
kubectl --context alice -n prod-apps delete pod echo
```

```console
Error from server (Forbidden): pods "echo" is forbidden: User "alice" cannot delete resource "pods" in API group "" in the namespace "prod-apps"
```

## With Helm: one chart, three environments

Teams rarely write raw manifests for every environment. A common pattern is one Helm chart, plus a small values file per environment with only what differs.

[`charts/hello`](../charts/hello) is a tiny web app that answers "Hello from <environment>". The files:

```text
charts/hello/
├── Chart.yaml
├── values.yaml         # defaults
├── values-dev.yaml     # environment: dev,  replicas: 1
├── values-test.yaml    # environment: test, replicas: 1
├── values-prod.yaml    # environment: prod, replicas: 2, more memory
└── templates/
    ├── deployment.yaml
    └── service.yaml
```

[`values-prod.yaml`](../charts/hello/values-prod.yaml), for example:

```yaml
environment: prod
replicas: 2
resources:
  requests:
    cpu: 50m
    memory: 32Mi
  limits:
    memory: 128Mi
```

Before installing, you can see exactly what Helm will create for an environment:

<!-- ci: expect-output Hello from test -->
```bash
helm template hello charts/hello -f charts/hello/values-test.yaml
```

alice installs dev and test. `--kube-context` is Helm's version of kubectl's `--context`:

```bash
helm --kube-context alice upgrade --install hello charts/hello \
  -n dev-apps -f charts/hello/values-dev.yaml --wait

helm --kube-context alice upgrade --install hello charts/hello \
  -n test-apps -f charts/hello/values-test.yaml --wait
```

rita installs prod:

```bash
helm --kube-context rita upgrade --install hello charts/hello \
  -n prod-apps -f charts/hello/values-prod.yaml --wait
```

Same chart, same release name, three namespaces. Helm keeps each release's history in its own namespace, so the three never collide. alice can't install into prod:

<!-- ci: expect-fail forbidden -->
```bash
helm --kube-context alice upgrade --install hello charts/hello \
  -n prod-apps -f charts/hello/values-prod.yaml
```

```console
Error: query: failed to query with labels: secrets is forbidden: User "alice" cannot list resource "secrets" in API group "" in the namespace "prod-apps"
```

It fails even earlier than you might expect. Helm stores each release in a Secret in the namespace, and the `view` role alice has in prod doesn't include Secrets, so Helm can't even look up the release.

### Check your work: call the app

Forward a local port to the dev service and call it. `port-forward` runs in the background (`&`), and `$!` keeps its process ID so you can stop it afterwards:

<!-- ci: expect-output Hello from dev -->
```bash
kubectl --context alice -n dev-apps port-forward svc/hello 8080:80 >/dev/null &
PF=$!
for i in $(seq 1 20); do curl -s localhost:8080 && break; sleep 1; done; echo
kill $PF
```

```console
Hello from dev
```

The same for prod, as rita:

<!-- ci: expect-output Hello from prod -->
```bash
kubectl --context rita -n prod-apps port-forward svc/hello 8081:80 >/dev/null &
PF=$!
for i in $(seq 1 20); do curl -s localhost:8081 && break; sleep 1; done; echo
kill $PF
```

Prod runs two replicas, both on the prod node:

<!-- ci: expect-output Running -->
```bash
kubectl --context rita -n prod-apps get pods -l app=hello -o wide
```

```console
NAME                     READY   STATUS    RESTARTS   AGE   IP           NODE                 NOMINATED NODE   READINESS GATES
hello-68f6d846cd-4lgkx   1/1     Running   0          5s    10.244.2.6   tenancy-lab-worker   <none>           <none>
hello-68f6d846cd-4x677   1/1     Running   0          4s    10.244.2.7   tenancy-lab-worker   <none>           <none>
```

And the dev tenant's budget now shows what dev uses:

<!-- ci: expect-output requests.memory -->
```bash
kubectl --context alice -n dev-apps get resourcequota
```

```console
NAME            REQUEST                                                      LIMIT   AGE
capsule-dev-0   pods: 3/40, requests.cpu: 30m/4, requests.memory: 80Mi/6Gi           35s
```

Three pods (echo, client and hello) use 30m of CPU and 80Mi of memory out of dev's budget. echo and client didn't ask for any resources, so they got the tenant's defaults from the LimitRange.

## How this maps to GitOps

With ArgoCD you'd write the same thing as three Applications (or one ApplicationSet that generates them). Each one points at the chart, its values file and its namespace. Only `destination.namespace` and the values file differ, because all three live on the same cluster:

```yaml
destination:
  server: https://kubernetes.default.svc   # the same for dev, test and prod
  namespace: dev-apps                      # test-apps, prod-apps
source:
  path: charts/hello
  helm:
    valueFiles: [values-dev.yaml]          # values-test.yaml, values-prod.yaml
```

[← 4. Add users and namespaces](04-users-and-namespaces.md) · [Next: 6. Quotas and network policies →](06-quotas-and-network-policies.md)
