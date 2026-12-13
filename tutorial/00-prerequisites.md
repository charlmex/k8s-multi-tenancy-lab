# 0. Prerequisites

[Next: 1. Create the cluster →](01-create-the-cluster.md)

You need a Linux machine, a Linux VM, or WSL2 on Windows. The tutorial was written on Ubuntu, and CI runs it on Ubuntu.

## Memory

The cluster has three nodes. With Capsule, the sample apps and, in chapter 8, two virtual clusters, plan on **8 GB of free memory** for Docker. On WSL2, set it in `%UserProfile%\.wslconfig` on Windows, then run `wsl --shutdown` and open WSL again:

```ini
[wsl2]
memory=8GB
```

## WSL2 only: cgroup v2

Kubernetes 1.35 and newer refuse to start on the older cgroup v1. Check:

<!-- ci: skip -->
```bash
stat -fc %T /sys/fs/cgroup
```

It must print `cgroup2fs`. If it prints `tmpfs`, add this line under `[wsl2]` in the same `.wslconfig`, then run `wsl --shutdown`:

```ini
kernelCommandLine = cgroup_no_v1=all
```

## Raise the inotify limits

Every kind node watches files, and the defaults are too low for three nodes. Without this, pods on the workers can fail with "too many open files".

<!-- ci: skip -->
```bash
sudo sysctl fs.inotify.max_user_watches=524288 fs.inotify.max_user_instances=512
```

## Install the tools

| Tool | Version used | What it's for |
|---|---|---|
| Docker | any recent | runs the kind nodes as containers |
| kind | v0.33.0 | creates Kubernetes clusters in Docker |
| kubectl | 1.37 | talks to the cluster |
| Helm | 3.8 or newer | installs Capsule, vcluster and the sample chart |
| openssl, curl, git | any | creating users, testing the app |

Docker: with Docker Desktop, turn on WSL integration for your distro. On plain Linux:

<!-- ci: skip -->
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker "$USER"   # then log out and back in
```

kind, kubectl and Helm:

<!-- ci: skip -->
```bash
cd /tmp
curl -Lo kind https://kind.sigs.k8s.io/dl/v0.33.0/kind-linux-amd64
sudo install kind /usr/local/bin/ && rm kind

curl -LO "https://dl.k8s.io/release/$(curl -Ls https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install kubectl /usr/local/bin/ && rm kubectl
cd -

curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
```

Check that everything answers:

<!-- ci: skip -->
```bash
docker version --format '{{.Server.Version}}'
kind version
kubectl version --client
helm version --short
```

## Get the code

<!-- ci: skip -->
```bash
git clone https://github.com/charlmex/k8s-multi-tenancy-lab.git
cd k8s-multi-tenancy-lab
```

Run every command in this tutorial from the repository's root folder.

[Next: 1. Create the cluster →](01-create-the-cluster.md)
