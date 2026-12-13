# 4. Add users and namespaces

[← 3. Create the tenants](03-create-the-tenants.md) · [Next: 5. Deploy applications →](05-deploy-applications.md)

## Create alice and rita

Kubernetes has no user database. It trusts whoever the API server can authenticate: an OIDC token from your identity provider, a service account token, or a **client certificate** signed by the cluster's certificate authority. The certificate's common name (`CN`) becomes the user name, and each organisation (`O`) becomes a group.

kind has no identity provider, so you'll make a certificate for each person. Kubernetes signs it for you through the CertificateSigningRequest API. The steps for one user:

1. Make a private key and a signing request with the user name and groups in the subject.
2. Send the request to Kubernetes as a `CertificateSigningRequest`.
3. Approve it as admin, and download the signed certificate.
4. Add the user and a kubectl context for them to your kubeconfig.

The function below does exactly that, so you can run it once per person:

```bash
mkdir -p .users

create_user() {
  local name=$1; shift
  local subject="/CN=$name"
  for group in "$@"; do subject="$subject/O=$group"; done

  # 1. Key and signing request
  openssl genrsa -out ".users/$name.key" 2048
  openssl req -new -key ".users/$name.key" -subj "$subject" -out ".users/$name.csr"

  # 2. Ask Kubernetes to sign it (valid for one day)
  kubectl delete csr "$name" --ignore-not-found
  kubectl apply -f - <<EOF
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: $name
spec:
  request: $(base64 -w0 < ".users/$name.csr")
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 86400
  usages: [client auth]
EOF

  # 3. Approve it and download the certificate
  kubectl certificate approve "$name"
  until kubectl get csr "$name" -o jsonpath='{.status.certificate}' | grep -q .; do sleep 1; done
  kubectl get csr "$name" -o jsonpath='{.status.certificate}' | base64 -d > ".users/$name.crt"

  # 4. A kubectl user and context for this person
  kubectl config set-credentials "$name" --embed-certs=true \
    --client-certificate=".users/$name.crt" --client-key=".users/$name.key"
  kubectl config set-context "$name" --cluster=kind-tenancy-lab --user="$name"
}

create_user alice projectcapsule.dev app-team
create_user rita  projectcapsule.dev release-managers
```

Both are in `projectcapsule.dev`, which makes them Capsule users (chapter 2). `app-team` makes alice an owner of dev and test, and `release-managers` makes rita the owner of prod (chapter 3).

Your current context is still the admin one. To act as someone else, add `--context alice` or `--context rita` to a command. Ask the API server who each context is:

<!-- ci: expect-output app-team -->
```bash
kubectl --context alice auth whoami
```

```console
ATTRIBUTE                                           VALUE
Username                                            alice
Groups                                              [app-team projectcapsule.dev system:authenticated]
Extra: authentication.kubernetes.io/credential-id   [X509SHA256=e2bfed03...]
```

The `.users` folder holds private keys. It's in `.gitignore`, so it can't be committed by accident.

## Create namespaces as a tenant owner

alice creates one namespace in dev and one in test. She needs no admin to do it:

```bash
kubectl --context alice create namespace dev-apps
kubectl --context alice create namespace test-apps
```

alice owns two tenants, so how does Capsule know which one `dev-apps` belongs to? From the prefix: `dev-` matches the `dev` tenant. That's another reason for `forceTenantPrefix`.

rita creates the prod namespace:

```bash
kubectl --context rita create namespace prod-apps
```

Now try what shouldn't work. alice can't create a namespace in prod, because she doesn't own that tenant:

<!-- ci: expect-fail prefix used doesn't match -->
```bash
kubectl --context alice create namespace prod-sneaky
```

```console
Error from server (Forbidden): admission webhook "namespaces.mutating.projectcapsule.dev" denied the request: The Namespace prefix used doesn't match any available Tenant
```

rita can't create one in dev. She only owns `prod`, so her namespaces must start with `prod-`:

<!-- ci: expect-fail must start with 'prod-' -->
```bash
kubectl --context rita create namespace dev-sneaky
```

```console
Error from server (Forbidden): admission webhook "namespaces.mutating.projectcapsule.dev" denied the request: The Namespace name must start with 'prod-' when ForceTenantPrefix is enabled in the Tenant.
```

## What Capsule did to each namespace

Look at the namespaces as admin. Capsule labelled each one with its tenant:

<!-- ci: expect-output tenant=prod -->
```bash
kubectl get namespaces -l capsule.clastix.io/tenant --show-labels
```

```console
NAME        STATUS   AGE   LABELS
dev-apps    Active   20s   capsule.clastix.io/tenant=dev,kubernetes.io/metadata.name=dev-apps
prod-apps   Active   15s   capsule.clastix.io/tenant=prod,kubernetes.io/metadata.name=prod-apps
test-apps   Active   18s   capsule.clastix.io/tenant=test,kubernetes.io/metadata.name=test-apps
```

It added the node selector annotation for the tenant's pool:

<!-- ci: expect-output pool=prod -->
```bash
kubectl get namespace prod-apps \
  -o jsonpath='{.metadata.annotations.scheduler\.alpha\.kubernetes\.io/node-selector}{"\n"}'
```

```console
pool=prod
```

And it filled the namespace with the tenant's quota, limits, network policy and role bindings. The quota is worked out across the whole tenant, so it can show up a second after the rest. Wait for it:

```bash
until kubectl -n dev-apps get resourcequota -o name | grep -q .; do sleep 1; done
```

<!-- ci: expect-output resourcequota/capsule-dev-0 -->
```bash
kubectl -n dev-apps get resourcequota,limitrange,networkpolicy,rolebinding
```

```console
NAME                          REQUEST                                          LIMIT   AGE
resourcequota/capsule-dev-0   pods: 0/40, requests.cpu: 0/4, requests.memory: 0/6Gi           5s

NAME                       CREATED AT
limitrange/capsule-dev-0   2026-12-13T13:13:25Z

NAME                                            POD-SELECTOR   AGE
networkpolicy.networking.k8s.io/capsule-dev-0   <none>         5s

NAME                                                                     ROLE                                    AGE
rolebinding.rbac.authorization.k8s.io/capsule:managed:cda0137c0cb8bb8e   ClusterRole/capsule-namespace-deleter   5s
rolebinding.rbac.authorization.k8s.io/capsule:managed:f768999ddef461e6   ClusterRole/admin                       5s
```

The `admin` binding is what lets alice deploy here, and `capsule-namespace-deleter` lets her delete the namespace. Nobody wrote these into `dev-apps`. A new dev namespace gets them too, and if someone deletes one, Capsule puts it back.

## The namespace quota

The test tenant may have 3 namespaces. alice already has `test-apps`. Create two more:

```bash
kubectl --context alice create namespace test-two
kubectl --context alice create namespace test-three
```

Capsule counts a tenant's namespaces in its status. Wait for the count to reach 3:

```bash
kubectl wait tenant/test --for=jsonpath='{.status.size}'=3 --timeout=60s
```

A fourth is refused:

<!-- ci: expect-fail Cannot exceed Namespace quota -->
```bash
kubectl --context alice create namespace test-four
```

```console
Error from server (Forbidden): admission webhook "namespaces.validating.projectcapsule.dev" denied the request: Cannot exceed Namespace quota: please, reach out to the system administrators
```

Owners can delete their own namespaces, which frees the quota again:

```bash
kubectl --context alice delete namespace test-two test-three --wait=false
```

`--wait=false` matters here. By default kubectl waits for the namespaces to disappear by watching the list of all namespaces, and alice isn't allowed to list them (you'll see why below). Without the flag, the command hangs.

## What each person can do

`kubectl auth can-i` asks the API server whether an action would be allowed. It prints `yes` or `no`.

alice can deploy to dev:

<!-- ci: expect-output ^yes -->
```bash
kubectl --context alice auth can-i create deployments -n dev-apps
```

Capsule writes the role bindings a moment after a namespace is created. Wait until alice's read-only binding is in prod, then check it:

```bash
until kubectl --context alice auth can-i list pods -n prod-apps >/dev/null 2>&1; do sleep 2; done
```

<!-- ci: expect-output ^yes -->
```bash
kubectl --context alice auth can-i list pods -n prod-apps
```

But she can't change prod:

<!-- ci: expect-fail ^no -->
```bash
kubectl --context alice auth can-i create deployments -n prod-apps
```

rita has nothing in dev:

<!-- ci: expect-fail ^no -->
```bash
kubectl --context rita auth can-i list pods -n dev-apps
```

And neither of them can list all namespaces. That's a cluster-wide read, and tenant owners only get rights inside their tenant:

<!-- ci: expect-fail forbidden -->
```bash
kubectl --context alice get namespaces
```

```console
Error from server (Forbidden): namespaces is forbidden: User "alice" cannot list resource "namespaces" in API group "" at the cluster scope
```

If your teams need to list "their" namespaces, Capsule has an optional [capsule-proxy](https://projectcapsule.dev/docs/proxy/) that filters cluster-wide lists down to what the user owns.

[← 3. Create the tenants](03-create-the-tenants.md) · [Next: 5. Deploy applications →](05-deploy-applications.md)
