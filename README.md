# 📝 AKS Automatic Sample App: Lab Notes

A small, security-minded notes app for learning **AKS Automatic**. It shows how a real multi-tier app runs on Azure Kubernetes Service with persistent storage, health probes, network policy, and locked-down pods. It is built to be deployed, poked at, and deleted.

[![Azure](https://img.shields.io/badge/Azure-AKS%20Automatic-0078D4?logo=microsoftazure&logoColor=white)](https://learn.microsoft.com/azure/aks/intro-aks-automatic)
![Kubernetes](https://img.shields.io/badge/Kubernetes-326CE5?logo=kubernetes&logoColor=white)
![Python](https://img.shields.io/badge/Python-3-3776AB?logo=python&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-scripts-5391FE?logo=powershell&logoColor=white)
[![Follow](https://img.shields.io/github/followers/waydenlee88?style=flat&logo=github&label=Follow)](https://github.com/waydenlee88)

> ⚠️ **Private lab only.** No user login, no production database HA. Never enter customer data or secrets.

---

## 🏗️ What you get

```mermaid
graph LR
    U([You<br/>browser]) -->|kubectl port-forward<br/>127.0.0.1:18080| W
    subgraph NS[Namespace: aks-sample-notes]
        W[notes-web<br/>2 replicas<br/>Python] -->|HTTP :8080<br/>NetworkPolicy allows web only| A[notes-api<br/>StatefulSet, 1 replica<br/>SQLite]
        A --> D[(1Gi Azure Disk<br/>PVC, managed-csi)]
    end
```

| Piece | What it is | Why it matters |
|---|---|---|
| `notes-web` | Deployment, 2 replicas, **required node anti-affinity** | The two replicas must land on different nodes, so AKS Automatic provisions nodes on demand |
| `notes-api` | StatefulSet, **1 replica**, SQLite in WAL mode | A single writer on a 1Gi Azure Disk PVC. **Do not scale it above one** |
| Services | ClusterIP only | No public load balancer, Ingress, or Gateway is created |
| Pod security | Non-root, read-only root filesystem, all capabilities dropped, seccomp, no Kubernetes API token mounted | Passes the `restricted` Pod Security level |
| Probes + limits | Startup, liveness, readiness, CPU/memory requests and limits | Safe self-healing and predictable scheduling |
| NetworkPolicy | Web pods may call the API; other ordinary pod ingress is denied | Shows default-deny thinking |
| Observability | JSON request logs (no note bodies) and `/metrics` text | Something real to look at in Azure Monitor |

The app code is shipped to the cluster as a **ConfigMap**, so you do not need a container registry. The container image is the public `mcr.microsoft.com/azure-cli` image, used only as a Python runtime. The app never calls Azure CLI or touches Azure credentials.

## 📁 Repository layout

```
├── app/
│   ├── app.py              the web and API server (Python standard library only)
│   └── index.html          the single-page UI
├── k8s/
│   └── deployment.yaml     every Kubernetes object in one file
├── scripts/                PowerShell helpers (Windows)
│   ├── config.ps1          shared settings
│   ├── context.ps1         points kubectl at this cluster only
│   ├── deploy.ps1          create the namespace and apply everything
│   ├── connect.ps1         port-forward to http://127.0.0.1:18080
│   └── cleanup.ps1         delete the sample (with safety checks)
└── .gitignore              keeps local state out of Git
```

## ✅ Prerequisites

- An Azure subscription and permission to create an AKS cluster.
- Windows with PowerShell. `connect.ps1` uses a Windows-only command to check the port.
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) **2.86.0 or later** (`az --version`).
- `kubectl` and `kubelogin`. Both install with `az aks install-cli`.
- An **AKS Automatic** cluster (next section).

## 🚀 Quick start

### 1. Create a cluster (skip if you have one)

```powershell
az login
az group create --name rg-aks-auto-demo --location eastus2
az aks create --resource-group rg-aks-auto-demo --name aks-auto-demo --sku automatic
```

AKS Automatic is only available in some regions. If you see `Automatic SKU is not supported in this region`, pick another one. The [official quickstart](https://learn.microsoft.com/azure/aks/automatic/quick-automatic-managed-network) lists the current options and extras.

When you create the cluster with the Azure CLI, your user is assigned **Azure Kubernetes Service RBAC Cluster Admin**, which this sample needs because it creates a namespace.

> Using different names? Set `$env:AKS_SAMPLE_GROUP` and `$env:AKS_SAMPLE_CLUSTER` before running the scripts. They use your current `az` subscription unless you set `$env:AKS_SAMPLE_SUBSCRIPTION`.

### 2. Deploy

```powershell
git clone https://github.com/waydenlee88/aks-automatic-sample-app
cd aks-automatic-sample-app
.\scripts\deploy.ps1
```

The first run fetches credentials into a sample-only kubeconfig (`.state\kubeconfig`) and asks you to sign in. Pods can stay `Pending` for several minutes while AKS Automatic provisions nodes and binds the disk. That is expected.

### 3. Open it

```powershell
.\scripts\connect.ps1
```

Keep that terminal open, then browse to **http://127.0.0.1:18080**. The app is reachable only from your own machine.

## 🔬 Things to try

1. **Persistence.** Add a note, refresh. It is stored in SQLite on the PVC.
2. **Inspect the namespace.**
   ```powershell
   . .\scripts\context.ps1
   kubectl -n aks-sample-notes get pods,pvc,svc
   kubectl -n aks-sample-notes logs deployment/notes-web --tail=30
   kubectl -n aks-sample-notes logs notes-api-0 --tail=30
   ```
3. **Survive a restart.** Recreate only the API pod, then refresh once it is ready again. Your note is still there.
   ```powershell
   kubectl -n aks-sample-notes delete pod notes-api-0
   kubectl -n aks-sample-notes rollout status statefulset/notes-api
   ```
   Do **not** delete the `notes-data` PVC.
4. **Hit the endpoints.** `/healthz`, `/readyz`, `/metrics`, `/api/info`, `/api/notes`.
5. **Look in the portal.** Kubernetes services → your cluster → Workloads, Services and ingresses, Storage, and Monitoring → Logs / Insights. This sample exposes custom metrics but does **not** install custom scraping, action groups, or alert notifications.

## 💸 Cost

The sample makes AKS Automatic provision **two workload nodes on demand** (because of the anti-affinity rule), and the data disk is billable. The cluster's own monitoring and security features may have separate costs. Deleting the sample may let nodes consolidate, but it does not promise an immediate drop in node charges, and it does not stop the cluster.

## 🧹 Cleanup

```powershell
.\scripts\cleanup.ps1
```

It verifies the cluster and the namespace ownership record, then asks you to type `DELETE aks-sample-notes`. It deletes the notes **and the data disk** with the namespace. It does **not** delete the AKS cluster.

To remove everything, including the cluster, and only if the resource group holds nothing else you need:

```powershell
az group delete --name rg-aks-auto-demo --yes --no-wait
```

## 🛠️ Troubleshooting

| Symptom | What to check |
|---|---|
| `Run "az login" first.` | Sign in, then rerun the script. |
| Pods stay `Pending` | Normal for a few minutes on AKS Automatic. Run `kubectl -n aks-sample-notes describe pod <name>` and read the Events. |
| `Port 18080 is already listening` | Run `.\scripts\connect.ps1 -Port 18081`. |
| `Kubeconfig does not match the intended cluster` | Delete `.state\kubeconfig` and rerun. The script fetches fresh credentials. |
| `The selected cluster is not AKS Automatic` | `deploy.ps1` only targets Automatic clusters. Check `az aks show --query sku.name`. |
| `Existing namespace has no local ownership record` | The script will not adopt a namespace it did not create. Remove it yourself only if you are sure it is yours. |

## 🎓 What this teaches

- How **AKS Automatic** provisions nodes in response to scheduling constraints.
- Why a stateful service with one writer is a StatefulSet plus a PVC, not a scaled Deployment.
- How probes, limits, PodDisruptionBudgets, and NetworkPolicy fit together.
- How to deploy small code without a registry (ConfigMap-mounted source).
- How to write scripts that check *which cluster they are talking to* before they change anything.

## ⚠️ Limitations

- One SQLite writer. No high availability for the data.
- No end-user authentication.
- HTTP inside the cluster; nothing is exposed publicly by this sample.
- Learning notes from a lab environment. Not official Microsoft guidance; views are my own.

## 🔗 Related

- [AKS Architecture Diagrams](https://github.com/waydenlee88/aks-architecture-diagrams): how ingress, platform operations, and storage fit together on AKS.

## 👤 About

Created by **Wayden Lee**, Azure support engineer focused on AKS, containers, and cloud learning.
[github.com/waydenlee88](https://github.com/waydenlee88)
