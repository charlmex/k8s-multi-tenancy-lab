# 9. Log in with Keycloak and LDAP (optional)

[← 8. Experiments in a virtual cluster](08-experiments-in-a-virtual-cluster.md) · [Next: 10. Clean up and going further →](10-clean-up-and-going-further.md)

So far alice and rita were certificates you made by hand. Most companies already have their people and teams in a directory such as LDAP or Active Directory, often behind Keycloak for single sign-on. This chapter connects the cluster to that, so that:

- people log in to Kubernetes with their normal company account,
- the **LDAP groups** they're already in decide which tenants they own,
- adding someone to a group gives them access, and removing them takes it away, with **no change in Kubernetes**.

The nice part is that Capsule doesn't care where users come from. On every request it only sees a user name and a list of groups. This chapter is about getting the right groups into that list.

This chapter is optional. It adds two containers next to the cluster (OpenLDAP and Keycloak), which use about 1 GB of extra memory.

## How the pieces fit

```mermaid
flowchart LR
  ldap["OpenLDAP<br/>people and groups:<br/>team-app, release-managers"]
  kc["Keycloak<br/>realm 'lab'<br/>reads users and groups from LDAP"]
  kubectl["kubectl<br/>with an ID token"]
  api["kube-apiserver<br/>trusts tokens from Keycloak"]
  capsule["Capsule<br/>tenant owners:<br/>oidc:team-app, oidc:release-managers"]
  ldap -- "user federation" --> kc
  kc -- "ID token with a groups claim" --> kubectl
  kubectl --> api
  api -- "user oidc:dana, groups oidc:team-app ..." --> capsule
```

1. **OpenLDAP** holds the people and the teams, as it would at a company.
2. **Keycloak** reads users and groups from LDAP (user federation). When someone logs in, it issues an OIDC **ID token** that lists their groups.
3. **kubectl** sends that token with every request.
4. The **API server** checks the token was signed by Keycloak, and takes the user name and groups from it.
5. **Capsule** and RBAC see those groups, exactly as they saw the certificate groups before.

The people in LDAP:

| Person | LDAP groups | Should be able to |
|---|---|---|
| **dana** | `k8s-users`, `team-app` | Own dev and test, read prod |
| **sam** | `k8s-users`, `release-managers` | Own prod |
| **lee**, a new joiner | `k8s-users` | Nothing yet |

Every password is `password`. The directory is in [`ldap/seed.ldif`](../ldap/seed.ldif).

## Step 1: Start OpenLDAP

Run OpenLDAP as a container on the `kind` Docker network. The cluster's nodes are containers on that network too, so they can reach it by name:

```bash
docker run -d --name openldap --network kind \
  --ulimit nofile=1024:1024 \
  -e LDAP_ORGANISATION="Lab" -e LDAP_DOMAIN="lab.local" -e LDAP_ADMIN_PASSWORD="admin" \
  -v "$PWD/ldap:/seed:ro" \
  osixia/openldap:1.5.0
```

- `LDAP_DOMAIN=lab.local` makes the directory's base `dc=lab,dc=local`.
- `--ulimit nofile=1024:1024` works around a known problem: with Docker's very high default file limit, this OpenLDAP image uses gigabytes of memory or hangs.
- The `ldap/` folder is mounted at `/seed`, so the container can read the seed file.

Wait until it answers, then load the people and groups:

```bash
until docker exec openldap ldapsearch -x -H ldap://localhost -b dc=lab,dc=local \
  -D cn=admin,dc=lab,dc=local -w admin >/dev/null 2>&1; do sleep 2; done

docker exec openldap ldapadd -x -H ldap://localhost \
  -D cn=admin,dc=lab,dc=local -w admin -f /seed/seed.ldif
```

### Check your work

List the groups and their members:

<!-- ci: expect-output cn=team-app -->
```bash
docker exec openldap ldapsearch -x -LLL -H ldap://localhost -b ou=groups,dc=lab,dc=local \
  -D cn=admin,dc=lab,dc=local -w admin member
```

```console
dn: ou=groups,dc=lab,dc=local

dn: cn=team-app,ou=groups,dc=lab,dc=local
member: uid=dana,ou=people,dc=lab,dc=local

dn: cn=k8s-users,ou=groups,dc=lab,dc=local
member: uid=dana,ou=people,dc=lab,dc=local
member: uid=sam,ou=people,dc=lab,dc=local
member: uid=lee,ou=people,dc=lab,dc=local

dn: cn=release-managers,ou=groups,dc=lab,dc=local
member: uid=sam,ou=people,dc=lab,dc=local
```

## Step 2: A TLS certificate for Keycloak

The API server only accepts tokens from an issuer it reaches over HTTPS. Keycloak will be at `https://keycloak.lab.local:8443`, and that same address has to work from two places:

- **inside the kind network**, where the API server runs. Docker resolves `keycloak.lab.local` there, because the Keycloak container gets it as a network alias.
- **on your machine**, where kubectl and your browser run. Add a line to `/etc/hosts` for that:

```bash
grep -q keycloak.lab.local /etc/hosts || echo "127.0.0.1 keycloak.lab.local" | sudo tee -a /etc/hosts
```

On WSL2, also add `127.0.0.1 keycloak.lab.local` to `C:\Windows\System32\drivers\etc\hosts` if you want to log in with a browser on Windows. WSL can rewrite `/etc/hosts` when it restarts, so check the line is still there after a `wsl --shutdown`.

Now make a small certificate authority (CA) and use it to sign a certificate for `keycloak.lab.local`. Later you'll tell the API server and kubectl to trust this CA:

```bash
mkdir -p .sso

# The CA: a key and a self-signed certificate
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=Lab CA" \
  -keyout .sso/ca.key -out .sso/ca.crt

# Keycloak's key, and a certificate for keycloak.lab.local signed by the CA
openssl req -newkey rsa:2048 -nodes -subj "/CN=keycloak.lab.local" \
  -keyout .sso/keycloak.key -out .sso/keycloak.csr
openssl x509 -req -in .sso/keycloak.csr -CA .sso/ca.crt -CAkey .sso/ca.key -CAcreateserial \
  -days 30 -extfile <(printf "subjectAltName=DNS:keycloak.lab.local") -out .sso/keycloak.crt

# Keycloak runs as a non-root user and must be able to read its key
chmod 644 .sso/keycloak.key
```

The `subjectAltName` is what clients check against the host name. `.sso/` is in `.gitignore`, like `.users/`.

## Step 3: Start Keycloak

```bash
docker run -d --name keycloak --network kind --network-alias keycloak.lab.local \
  -p 127.0.0.1:8443:8443 \
  -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
  -v "$PWD/.sso:/certs:ro" \
  quay.io/keycloak/keycloak:26.8.2 start-dev \
  --hostname=https://keycloak.lab.local:8443 \
  --https-certificate-file=/certs/keycloak.crt \
  --https-certificate-key-file=/certs/keycloak.key
```

- `--network-alias keycloak.lab.local` is the name the API server will use.
- `-p 127.0.0.1:8443:8443` makes it reachable from your machine, at the same port.
- `--hostname` fixes the URL Keycloak puts in its tokens as the issuer (`iss`). It must match what the API server expects, whichever address a request came in on.
- `start-dev` is Keycloak's development mode: an in-memory database and relaxed settings. Never use it in production.

Keycloak takes up to a minute to start:

```bash
until curl -sf --cacert .sso/ca.crt https://keycloak.lab.local:8443/realms/master >/dev/null; do sleep 3; done
```

`--cacert .sso/ca.crt` tells curl to trust your CA. If this loop finishes, the host name, the certificate and the port all work from your machine.

## Step 4: Connect Keycloak to LDAP

You'll configure Keycloak with `kcadm.sh`, its command-line admin tool, which is already in the container. Each command matches a page in the admin console (`https://keycloak.lab.local:8443/admin`, user `admin`, password `admin`), so you can look at the result there.

Log `kcadm` in to Keycloak, then create a realm called `lab`:

```bash
kcadm() { docker exec -i keycloak /opt/keycloak/bin/kcadm.sh "$@"; }

kcadm config credentials --server http://localhost:8080 --realm master --user admin --password admin

kcadm create realms -s realm=lab -s enabled=true -s accessTokenLifespan=600
REALM_ID=$(kcadm get realms/lab --fields id --format csv --noquotes)
```

A **realm** is a separate space of users, groups and applications. `accessTokenLifespan=600` makes tokens valid for 10 minutes. You'll see later why that number matters.

### User federation

This tells Keycloak where the people are. It's **User federation → Add LDAP provider** in the console:

```bash
LDAP_ID=$(kcadm create components -r lab -i -f - <<EOF
{
  "name": "company-ldap",
  "providerId": "ldap",
  "providerType": "org.keycloak.storage.UserStorageProvider",
  "parentId": "$REALM_ID",
  "config": {
    "enabled": ["true"],
    "vendor": ["other"],
    "connectionUrl": ["ldap://openldap:389"],
    "bindDn": ["cn=admin,dc=lab,dc=local"],
    "bindCredential": ["admin"],
    "usersDn": ["ou=people,dc=lab,dc=local"],
    "userObjectClasses": ["inetOrgPerson"],
    "usernameLDAPAttribute": ["uid"],
    "rdnLDAPAttribute": ["uid"],
    "uuidLDAPAttribute": ["entryUUID"],
    "searchScope": ["1"],
    "authType": ["simple"],
    "editMode": ["READ_ONLY"],
    "cachePolicy": ["NO_CACHE"]
  }
}
EOF
)
```

- `connectionUrl`: Keycloak reaches OpenLDAP by its container name.
- `bindDn` and `bindCredential`: the account Keycloak uses to search the directory. In real life this is a read-only service account.
- `usersDn` and `userObjectClasses`: where people are, and what an entry for a person looks like. `uid` is the login name.
- `editMode: READ_ONLY`: LDAP stays the source of truth. Keycloak never writes to it.
- `cachePolicy: NO_CACHE`: Keycloak reads users from LDAP every time instead of caching them, so a change in LDAP shows up at the next login. That's what you want for this chapter. In production you'd usually cache for a few minutes.

### Groups from LDAP

The provider above only brings in people. A **group-ldap-mapper** brings in the groups and who is in them. It's the provider's **Mappers** tab in the console:

```bash
MAPPER_ID=$(kcadm create components -r lab -i -f - <<EOF
{
  "name": "groups",
  "providerId": "group-ldap-mapper",
  "providerType": "org.keycloak.storage.ldap.mappers.LDAPStorageMapper",
  "parentId": "$LDAP_ID",
  "config": {
    "groups.dn": ["ou=groups,dc=lab,dc=local"],
    "group.name.ldap.attribute": ["cn"],
    "group.object.classes": ["groupOfNames"],
    "membership.ldap.attribute": ["member"],
    "membership.attribute.type": ["DN"],
    "membership.user.ldap.attribute": ["uid"],
    "user.roles.retrieve.strategy": ["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"],
    "mode": ["READ_ONLY"],
    "preserve.group.inheritance": ["false"],
    "ignore.missing.groups": ["false"],
    "drop.non.existing.groups.during.sync": ["false"],
    "groups.path": ["/"]
  }
}
EOF
)

kcadm create "user-storage/$LDAP_ID/mappers/$MAPPER_ID/sync?direction=fedToKeycloak" -r lab
```

- `groups.dn`, `group.object.classes` and `group.name.ldap.attribute`: groups are `groupOfNames` entries under `ou=groups`, named by their `cn`.
- `membership.ldap.attribute: member` with type `DN`: a group lists its members by their full DN, which is how `groupOfNames` works. Active Directory works the same way.
- `mode: READ_ONLY`: membership is read from LDAP, not stored in Keycloak. That's what makes adding and removing people in LDAP take effect.
- The last command syncs the groups themselves into Keycloak once. Who is in them is still read from LDAP at every login.

### The client for Kubernetes

Kubernetes is an application that people log in to, so it needs a **client** in the realm. A mapper on the client puts the user's groups into the token as a `groups` claim:

```bash
kcadm create clients -r lab -f - <<'EOF'
{
  "clientId": "kubernetes",
  "publicClient": true,
  "standardFlowEnabled": true,
  "directAccessGrantsEnabled": true,
  "redirectUris": ["http://localhost:8000", "http://localhost:18000"],
  "protocolMappers": [
    {
      "name": "groups",
      "protocol": "openid-connect",
      "protocolMapper": "oidc-group-membership-mapper",
      "config": {
        "claim.name": "groups",
        "full.path": "false",
        "id.token.claim": "true",
        "access.token.claim": "true",
        "userinfo.token.claim": "true"
      }
    }
  ]
}
EOF
```

- `publicClient`: kubectl runs on people's machines and can't keep a secret, so the client has none. Login is protected by PKCE instead.
- `standardFlowEnabled` and `redirectUris`: the browser login used by kubelogin, which listens on `localhost:8000` (or `18000` if that's taken).
- `directAccessGrantsEnabled`: lets a script swap a user name and password for a token, without a browser. This tutorial uses it so CI can run this chapter. **Turn it off in production.**
- `full.path: false`: the claim says `team-app`, not `/team-app`.

### Check your work

Keycloak sees the LDAP groups:

<!-- ci: expect-output release-managers -->
```bash
kcadm get groups -r lab --fields name
```

```console
[ {
  "name" : "k8s-users"
}, {
  "name" : "release-managers"
}, {
  "name" : "team-app"
} ]
```

Get a token for dana without a browser, and look inside it. A token has three parts separated by dots. The middle part is the claims, base64-encoded:

```bash
get_token() { # user → an ID token for that user
  curl -sf --cacert .sso/ca.crt \
    https://keycloak.lab.local:8443/realms/lab/protocol/openid-connect/token \
    -d grant_type=password -d client_id=kubernetes -d scope=openid \
    -d username="$1" -d password=password \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["id_token"])'
}

show_claims() { # token → the claims Kubernetes will use
  python3 -c '
import base64, json, sys
part = sys.argv[1].split(".")[1]
claims = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))
print(json.dumps({k: claims.get(k) for k in ("iss", "aud", "preferred_username", "groups")}, indent=2))
' "$1"
}
```

<!-- ci: expect-output team-app -->
```bash
show_claims "$(get_token dana)"
```

```console
{
  "iss": "https://keycloak.lab.local:8443/realms/lab",
  "aud": "kubernetes",
  "preferred_username": "dana",
  "groups": [
    "k8s-users",
    "team-app"
  ]
}
```

That's the whole contract: the issuer, the audience (the client ID), a user name and the groups from LDAP.

## Step 5: Make the API server trust Keycloak

The API server needs to know three things: which issuer to trust, how to check its certificate, and which claims hold the user name and groups. That goes in an **AuthenticationConfiguration** file:

```bash
cat > .sso/authentication-config.yaml <<EOF
apiVersion: apiserver.config.k8s.io/v1
kind: AuthenticationConfiguration
jwt:
  - issuer:
      url: https://keycloak.lab.local:8443/realms/lab
      audiences: [kubernetes]
      certificateAuthority: |
$(sed 's/^/        /' .sso/ca.crt)
    claimMappings:
      username:
        claim: preferred_username
        prefix: "oidc:"
      groups:
        claim: groups
        prefix: "oidc:"
EOF
```

- `issuer.url` must be exactly the `iss` in the token. The API server also fetches Keycloak's signing keys from there.
- `audiences`: only tokens made for the `kubernetes` client are accepted.
- `certificateAuthority`: your CA, so the API server trusts Keycloak's certificate.
- `claimMappings`: the user name comes from `preferred_username`, the groups from `groups`. Both get the prefix `oidc:`, so dana becomes `oidc:dana` and her team `oidc:team-app`. The prefix stops a token from ever passing itself off as a certificate user, or as a built-in group like `system:masters`.

The API server reads this file at start-up, so it has to be on the control-plane node and passed with `--authentication-config`. On a kind or kubeadm cluster, the API server is a **static pod**: the kubelet runs whatever manifest is in `/etc/kubernetes/manifests/` on the node, and restarts the pod when the file changes. You'd do the same on a real control-plane machine over SSH. Here the node is a container, so you use `docker cp`:

```bash
NODE=tenancy-lab-control-plane

# Put the config file on the node
docker exec "$NODE" mkdir -p /etc/kubernetes/auth
docker cp .sso/authentication-config.yaml "$NODE":/etc/kubernetes/auth/authentication-config.yaml

# Copy the API server's manifest out, and keep the original
docker cp "$NODE":/etc/kubernetes/manifests/kube-apiserver.yaml .sso/kube-apiserver.orig.yaml

# Add the flag, and mount the folder into the pod
kubectl patch --local -f .sso/kube-apiserver.orig.yaml --type=json -o yaml -p '[
  {"op": "add", "path": "/spec/containers/0/command/-",
   "value": "--authentication-config=/etc/kubernetes/auth/authentication-config.yaml"},
  {"op": "add", "path": "/spec/containers/0/volumeMounts/-",
   "value": {"name": "auth-config", "mountPath": "/etc/kubernetes/auth", "readOnly": true}},
  {"op": "add", "path": "/spec/volumes/-",
   "value": {"name": "auth-config", "hostPath": {"path": "/etc/kubernetes/auth", "type": "DirectoryOrCreate"}}}
]' > .sso/kube-apiserver.yaml

# Put it back. The kubelet notices and restarts the API server.
docker cp .sso/kube-apiserver.yaml "$NODE":/etc/kubernetes/manifests/kube-apiserver.yaml
```

`kubectl patch --local` edits a file without talking to the cluster. The original stays in `.sso/`, outside the manifests folder. Never leave a backup copy *inside* `/etc/kubernetes/manifests/`: the kubelet would try to run it as a second API server.

The API server is down for 30 seconds or so while it restarts. Wait for the new one, then until it's ready:

```bash
until kubectl -n kube-system get pod -l component=kube-apiserver \
  -o jsonpath='{.items[0].spec.containers[0].command}' 2>/dev/null | grep -q authentication-config; do
  sleep 3
done
until kubectl get --raw /readyz >/dev/null 2>&1; do sleep 2; done
```

If the API server doesn't come back, look at its logs on the node with `docker exec "$NODE" crictl ps -a | grep kube-apiserver` and `crictl logs <id>`. Most often it's a typo in the config file. To undo, copy `.sso/kube-apiserver.orig.yaml` back.

The API server reloads this file by itself when it changes, so later changes (another issuer, different claims) don't need another restart.

## Step 6: Tell Capsule about the LDAP groups

Two changes, both on the Kubernetes side. They're one-off: from now on, people join and leave teams only in LDAP.

**Which people are Capsule users.** Chapter 2 made `projectcapsule.dev` the Capsule user group. Add LDAP's `k8s-users` group as well, with the `oidc:` prefix. [`capsule/values-ldap.yaml`](../capsule/values-ldap.yaml) has both, and Helm layers it over the original values:

```bash
helm upgrade capsule oci://ghcr.io/projectcapsule/charts/capsule --version 0.15.2 \
  -n capsule-system -f capsule/values.yaml -f capsule/values-ldap.yaml --wait
```

**Who owns which tenant.** Add the LDAP teams as owners, next to the existing certificate groups. dev and test get `oidc:team-app`, prod gets `oidc:release-managers`, and `oidc:team-app` also gets prod's read-only binding:

```bash
for t in dev test; do
  kubectl patch tenant "$t" --type=json \
    -p '[{"op": "add", "path": "/spec/owners/-", "value": {"kind": "Group", "name": "oidc:team-app"}}]'
done

kubectl patch tenant prod --type=json -p '[
  {"op": "add", "path": "/spec/owners/-", "value": {"kind": "Group", "name": "oidc:release-managers"}},
  {"op": "add", "path": "/spec/additionalRoleBindings/0/subjects/-",
   "value": {"apiGroup": "rbac.authorization.k8s.io", "kind": "Group", "name": "oidc:team-app"}}
]'
```

In your own cluster you'd write these groups straight into the tenant files. They're patched here so the earlier chapters still work on their own.

Capsule adds the new owners' role bindings to the tenants' existing namespaces. Wait until it has:

```bash
until kubectl get rolebindings -n dev-apps -o yaml | grep -q "oidc:team-app"; do sleep 2; done
until kubectl get rolebindings -n prod-apps -o yaml | grep -q "oidc:release-managers"; do sleep 2; done
```

## Step 7: Log in

### With a browser: kubelogin

This is how people log in day to day. [kubelogin](https://github.com/int128/kubelogin) is a kubectl plugin that opens the Keycloak login page, and hands the token to kubectl. It renews the token when it expires.

<!-- ci: skip -->
```bash
cd /tmp
curl -LO https://github.com/int128/kubelogin/releases/download/v1.36.5/kubelogin_linux_amd64.zip
unzip -o kubelogin_linux_amd64.zip kubelogin && sudo install kubelogin /usr/local/bin/kubectl-oidc_login
rm -f kubelogin kubelogin_linux_amd64.zip
cd -
```

Add a kubectl user that runs kubelogin to get its token, and a context for it:

<!-- ci: skip -->
```bash
kubectl config set-credentials keycloak \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=IfAvailable \
  --exec-command=kubectl \
  --exec-arg=oidc-login --exec-arg=get-token \
  --exec-arg=--oidc-issuer-url=https://keycloak.lab.local:8443/realms/lab \
  --exec-arg=--oidc-client-id=kubernetes \
  --exec-arg=--certificate-authority="$PWD/.sso/ca.crt"
kubectl config set-context keycloak --cluster=kind-tenancy-lab --user=keycloak
```

Now any command with `--context keycloak` opens your browser at the Keycloak login page. Log in as `dana` with password `password`:

<!-- ci: skip -->
```bash
kubectl --context keycloak auth whoami
```

Your browser will warn about the certificate, because it doesn't know your lab CA. That's expected here. To log in as someone else, clear kubelogin's cached token first with `kubectl oidc-login clean`.

This is the context you'd hand to your teams. Everyone uses the same kubeconfig, and Keycloak decides who they are.

### Without a browser

To compare three people side by side, and so CI can run this chapter, give each person a context that carries a token fetched with `get_token` from step 4:

```bash
login_as() { # user → a kubectl context named after the user, with a fresh token
  kubectl config set-credentials "$1" --token="$(get_token "$1")"
  kubectl config set-context "$1" --cluster=kind-tenancy-lab --user="$1"
}

login_as dana
login_as sam
login_as lee
```

Running `login_as` again fetches a new token. That's the same as logging in again.

## Check your work: LDAP groups own the tenants

Ask the API server who dana is:

<!-- ci: expect-output oidc:team-app -->
```bash
kubectl --context dana auth whoami
```

```console
ATTRIBUTE                                           VALUE
Username                                            oidc:dana
Groups                                              [oidc:k8s-users oidc:team-app system:authenticated]
Extra: authentication.kubernetes.io/credential-id   [JTI=e45d5e42-cb2e-cd44-6d90-5e7d2b516c53]
```

The groups come from LDAP, through Keycloak, with the prefix from the AuthenticationConfiguration. Kubernetes has no record of dana anywhere, yet she can work in dev:

<!-- ci: expect-output ^yes -->
```bash
kubectl --context dana auth can-i create deployments -n dev-apps
```

She can create her own dev namespace, like alice did:

<!-- ci: expect-output created -->
```bash
kubectl --context dana create namespace dev-dana
```

And she can read prod but not change it:

<!-- ci: expect-output ^yes -->
```bash
kubectl --context dana auth can-i list pods -n prod-apps
```

<!-- ci: expect-fail ^no -->
```bash
kubectl --context dana auth can-i create deployments -n prod-apps
```

sam, from `release-managers`, owns prod:

<!-- ci: expect-output ^yes -->
```bash
kubectl --context sam auth can-i create deployments -n prod-apps
```

lee is in `k8s-users` but no team yet, so he has nothing:

<!-- ci: expect-fail ^no -->
```bash
kubectl --context lee auth can-i create deployments -n dev-apps
```

<!-- ci: expect-fail do not have any Tenant -->
```bash
kubectl --context lee create namespace dev-lee
```

```console
Error from server (Forbidden): admission webhook "namespaces.mutating.projectcapsule.dev" denied the request: You do not have any Tenant assigned: please, reach out to the system administrators
```

## Joining and leaving a team, only in LDAP

lee joins the application team. The directory admin adds him to `team-app` in LDAP, and nothing else:

```bash
docker exec -i openldap ldapmodify -x -H ldap://localhost -D cn=admin,dc=lab,dc=local -w admin <<EOF
dn: cn=team-app,ou=groups,dc=lab,dc=local
changetype: modify
add: member
member: uid=lee,ou=people,dc=lab,dc=local
EOF
```

lee logs in again and gets a new token:

```bash
login_as lee
```

<!-- ci: expect-output oidc:team-app -->
```bash
kubectl --context lee auth whoami
```

```console
ATTRIBUTE                                           VALUE
Username                                            oidc:lee
Groups                                              [oidc:k8s-users oidc:team-app system:authenticated]
...
```

<!-- ci: expect-output ^yes -->
```bash
kubectl --context lee auth can-i create deployments -n dev-apps
```

lee now owns dev and test. Nobody touched a Tenant, a RoleBinding or a kubeconfig.

Later, lee moves to another team. Remove him from `team-app` in LDAP:

```bash
docker exec -i openldap ldapmodify -x -H ldap://localhost -D cn=admin,dc=lab,dc=local -w admin <<EOF
dn: cn=team-app,ou=groups,dc=lab,dc=local
changetype: modify
delete: member
member: uid=lee,ou=people,dc=lab,dc=local
EOF
```

His **current** token still says `team-app`, so it still works:

<!-- ci: expect-output ^yes -->
```bash
kubectl --context lee auth can-i create deployments -n dev-apps
```

A token is a signed statement that's true until it expires. The API server doesn't ask Keycloak again on every request. That's why the realm's tokens last only 10 minutes (step 4). As soon as lee gets a new token, the access is gone:

```bash
login_as lee
```

<!-- ci: expect-fail ^no -->
```bash
kubectl --context lee auth can-i create deployments -n dev-apps
```

kubelogin fetches a new token when the old one expires, so in practice access follows LDAP within one token lifetime. Pick that lifetime on purpose: shorter means faster removal, and more logins.

## Taking this to production

- **Keycloak**: run it in production mode with a real database, more than one replica, and a certificate from your company CA. Turn off `directAccessGrantsEnabled` on the `kubernetes` client.
- **LDAP**: bind with a read-only service account over LDAPS (`ldaps://`, port 636), and let Keycloak cache users for a few minutes.
- **Managed clusters** (EKS, AKS, GKE) don't let you edit the API server's manifest. They have their own way to add an OIDC issuer, and the claim mappings are the same idea.
- **Group prefix**: keep one. It stops anyone who can create a group in Keycloak or LDAP from naming it `system:masters`.
- **Token lifetime**: decide how quickly a removal must take effect, and set the token lifetime to match.
- **The same groups everywhere**: ArgoCD, Grafana and Rancher can read the same `groups` claim from the same Keycloak realm, so one LDAP group decides access in all of them.

[← 8. Experiments in a virtual cluster](08-experiments-in-a-virtual-cluster.md) · [Next: 10. Clean up and going further →](10-clean-up-and-going-further.md)
