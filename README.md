# UDA Kubernetes HA Cluster on AWS

A reproducible **Kubernetes high-availability lab** on AWS using **kubeadm**, **Amazon Linux 2023**, three stacked-etcd control planes, three workers, and an AWS Network Load Balancer as the stable API endpoint.

> **Lab warning:** This project intentionally uses public subnets and broad node instance-profile access to simplify hands-on learning. It is not a fully hardened production architecture.

## Architecture

```mermaid
flowchart TB
    Admin[MAC / Admin Host] -->|TCP 6443| NLB[AWS Network Load Balancer]
    NLB --> CP1[uda-cp1\nControl Plane + etcd]
    NLB --> CP2[uda-cp2\nControl Plane + etcd]
    NLB --> CP3[uda-cp3\nControl Plane + etcd]
    CP1 --- W1[uda-wn1\nWorker]
    CP2 --- W2[uda-wn2\nWorker]
    CP3 --- W3[uda-wn3\nWorker]
    W1 & W2 & W3 --> ADDONS[Calico · Rancher · ALB Controller · EBS CSI\nPrometheus · Grafana · Mimir · Kubeshark]
```

## Execution-location legend

| Label | Run the command from |
|---|---|
| **MAC** | Your local macOS/Linux administration workstation |
| **ALL NODES** | CP1, CP2, CP3, WN1, WN2, and WN3 |
| **CP1** | First control-plane EC2 instance only |
| **CONTROL PLANES** | CP1, CP2, and CP3 |
| **WORKERS** | WN1, WN2, and WN3 |
| **KUBECTL ADMIN HOST** | CP1 or your Mac after copying kubeconfig |

## Repository structure

```text
.
├── README.md
├── config/
│   ├── cluster.env.example
│   └── kubeadm-init.yaml.tpl
├── docs/
│   └── Kubernetes_HA_AWS_Demo_Guide_Updated.docx
├── helm-values/
│   ├── mimir-values.yaml
│   └── monitoring-values.yaml
├── manifests/
│   ├── 11-alb-demo.yaml
│   └── 12-ebs-test.yaml
├── policies/
│   └── node-trust-policy.json
└── scripts/
    ├── 00-check-prerequisites.sh
    ├── 01-create-aws-infrastructure.sh
    ├── 02-common-node-setup.sh
    ├── 03-discover-node-addresses.sh
    ├── 04-prepare-all-nodes.sh
    ├── 05-render-kubeadm-config.sh
    ├── 06-bootstrap-cluster.sh
    ├── 07-configure-local-kubectl.sh
    ├── 08-install-addons.sh
    ├── 09-configure-mimir.sh
    ├── 10-deploy-alb-demo.sh
    ├── 11-validate-cluster.sh
    ├── 98-remove-kubernetes-workloads.sh
    └── 99-delete-aws-infrastructure.sh
```

## Target layout

| Node | Role | Private IP | Default size |
|---|---|---:|---|
| uda-cp1 | Control plane + etcd | 10.20.1.10 | t3.large |
| uda-cp2 | Control plane + etcd | 10.20.2.10 | t3.large |
| uda-cp3 | Control plane + etcd | 10.20.3.10 | t3.large |
| uda-wn1 | Worker | 10.20.1.21 | t3.large |
| uda-wn2 | Worker | 10.20.2.21 | t3.large |
| uda-wn3 | Worker | 10.20.3.21 | t3.large |

Network ranges: VPC `10.20.0.0/16`, services `10.96.0.0/12`, Calico pods `192.168.0.0/16`.

# Step-by-step installation

## 1. Install local tools — **MAC**

macOS:

```bash
brew update
brew install awscli kubectl helm jq
```

Verify:

```bash
aws --version
kubectl version --client
helm version
jq --version
```

## 2. Configure AWS — **MAC**

```bash
aws configure --profile uda-admin
export AWS_PROFILE=uda-admin
export AWS_REGION=us-east-1
aws sts get-caller-identity
```

The caller needs permissions for VPC, EC2, ELBv2, IAM, SSM parameter lookup, and EBS.

## 3. Prepare project configuration — **MAC**

```bash
cp config/cluster.env.example config/cluster.env
vi config/cluster.env
source config/cluster.env
```

## 4. Create/import the SSH key — **MAC**

Run from the repository root:

```bash
ssh-keygen -t ed25519 -f uda-key -C "uda-kubernetes-lab" -N ""
aws ec2 import-key-pair \
  --key-name uda-key \
  --public-key-material fileb://uda-key.pub \
  --region "$AWS_REGION"
```

Do not commit `uda-key` or `uda-key.pub`.

## 5. Check prerequisites — **MAC**

```bash
source config/cluster.env
./scripts/00-check-prerequisites.sh
```

## 6. Create AWS infrastructure — **MAC**

```bash
./scripts/01-create-aws-infrastructure.sh
```

This creates the VPC, three public subnets, route table, security groups, IAM role/profile, six EC2 instances, API NLB, and `uda-env.sh`.

## 7. Discover node public addresses — **MAC**

```bash
./scripts/03-discover-node-addresses.sh
source node-addresses.env
```

## 8. Prepare all six nodes — **MAC**, remotely executed on **ALL NODES**

```bash
./scripts/04-prepare-all-nodes.sh
```

The script copies `02-common-node-setup.sh` to every instance and installs/configures containerd, kubelet, kubeadm, kubectl, kernel modules, sysctl, CRI endpoints, hostnames, and `/etc/hosts`.

A restarting kubelet is expected before the node is initialized or joined.

## 9. Bootstrap the HA cluster — **MAC**, remotely executed on **CP1 / CONTROL PLANES / WORKERS**

```bash
./scripts/06-bootstrap-cluster.sh
```

This renders kubeadm configuration, initializes CP1, generates fresh join credentials, joins CP2/CP3, joins WN1/WN2/WN3, and installs Calico.

Watch readiness from CP1 if needed:

```bash
ssh -i uda-key ec2-user@"$CP1_PUBLIC"
kubectl get nodes -w
```

## 10. Configure kubectl locally — **MAC**

```bash
./scripts/07-configure-local-kubectl.sh
export KUBECONFIG="$HOME/.kube/uda-config"
kubectl get nodes -o wide
```

`admin.conf` grants cluster-admin access. Store it securely and never commit it.

## 11. Validate control-plane HA and etcd — **CP1**

```bash
kubectl get --raw='/readyz?verbose'
kubectl -n kube-system get pods -o wide
```

For etcd membership, install `etcdctl` if it is not available, then run:

```bash
sudo ETCDCTL_API=3 etcdctl \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  member list -w table
```

## 12. Install cluster add-ons — **KUBECTL ADMIN HOST**

```bash
export KUBECONFIG="$HOME/.kube/uda-config"
export RANCHER_BOOTSTRAP_PASSWORD='ChangeMe-Strong-Password'
./scripts/08-install-addons.sh
```

Installed components:

- Metrics Server
- cert-manager
- Rancher (three replicas, demo NodePort)
- AWS Load Balancer Controller
- Amazon EBS CSI Driver
- encrypted gp3 StorageClass, PVC, and test pod
- kube-prometheus-stack
- reduced Grafana Mimir deployment

The script follows the document’s validation corrections:

- Downloads and attaches the official AWS Load Balancer Controller IAM policy.
- Uses `AmazonEBSCSIDriverPolicy`.
- Does **not** enable EBS CSI controller `hostNetwork`.
- Uses a separate monitoring values file so zsh does not interpret Helm array syntax.

## 13. Wait for add-ons — **KUBECTL ADMIN HOST**

```bash
kubectl get pods -A -w
```

For this six-node lab, monitoring and Mimir may take significant CPU and memory.

## 14. Configure Prometheus remote_write to Mimir — **KUBECTL ADMIN HOST**

```bash
./scripts/09-configure-mimir.sh
```

The script discovers the real Prometheus custom-resource name and uses the corrected gateway URL:

```text
http://uda-mimir-gateway.mimir.svc:80/api/v1/push
```

## 15. Deploy and test an ALB-backed application — **KUBECTL ADMIN HOST**

```bash
./scripts/10-deploy-alb-demo.sh
```

Wait for the Ingress `ADDRESS`, then open the ALB DNS name in a browser.

## 16. Access Rancher — **MAC**

Discover the HTTPS NodePort:

```bash
kubectl -n cattle-system get svc rancher
```

Open:

```text
https://<ANY_WORKER_PUBLIC_IP>:<HTTPS_NODEPORT>
```

A certificate warning is expected in this demo configuration.

## 17. Access Grafana — **MAC**

```bash
kubectl -n monitoring port-forward svc/uda-monitoring-grafana 3000:80
```

If the service name differs, find it:

```bash
kubectl -n monitoring get svc | grep grafana
```

Retrieve the actual secret dynamically:

```bash
GRAFANA_SECRET=$(kubectl -n monitoring get secret \
  -l app.kubernetes.io/name=grafana \
  -o jsonpath='{.items[0].metadata.name}')
kubectl -n monitoring get secret "$GRAFANA_SECRET" \
  -o jsonpath='{.data.admin-password}' | base64 --decode; echo
```

Open `http://localhost:3000`; username is `admin`.

## 18. Query Mimir — **MAC**

Terminal 1:

```bash
kubectl -n mimir port-forward svc/uda-mimir-gateway 8080:80
```

Terminal 2:

```bash
curl -G -H 'X-Scope-OrgID: uda' \
  --data-urlencode 'query=up' \
  http://localhost:8080/prometheus/api/v1/query | jq .
```

## 19. Use Kubeshark — **MAC**

```bash
brew install kubeshark
export KUBECONFIG="$HOME/.kube/uda-config"
kubeshark tap -A
```

Use packet capture only where authorized. Remove temporary components with `kubeshark clean`.

## 20. Final validation — **KUBECTL ADMIN HOST**

```bash
./scripts/11-validate-cluster.sh
```

Success conditions:

- CP1, CP2, and CP3 are Ready and run control-plane static pods and stacked etcd.
- WN1, WN2, and WN3 are Ready.
- Calico components are Running.
- `kubectl` works through the NLB endpoint.
- Rancher has three Ready replicas.
- The demo Ingress receives an ALB address and serves NGINX.
- `uda-ebs-pvc` is Bound and `/data/result.txt` is readable.
- Prometheus, Grafana, and reduced Mimir components are Running.

# Troubleshooting

## Node remains NotReady — **AFFECTED NODE / KUBECTL ADMIN HOST**

```bash
sudo systemctl status kubelet --no-pager
sudo journalctl -u kubelet -n 100 --no-pager
sudo crictl info
sudo crictl ps -a
kubectl -n calico-system get pods -o wide
kubectl describe node <NODE_NAME>
```

## Join token expired — **CP1**

```bash
sudo kubeadm token create --print-join-command
sudo kubeadm init phase upload-certs --upload-certs
```

## NLB target unhealthy — **MAC and CONTROL PLANES**

MAC:

```bash
source uda-env.sh
aws elbv2 describe-target-health --target-group-arn "$UDA_TG_ARN" --output table
```

Each control plane:

```bash
sudo ss -lntp | grep 6443
sudo crictl ps | grep kube-apiserver
```

## ALB is missing or returns 503 — **KUBECTL ADMIN HOST**

```bash
kubectl -n kube-system logs deployment/aws-load-balancer-controller --tail=200
kubectl describe ingress uda-web
kubectl get targetgroupbinding -A
```

A temporary 503 can occur until provider IDs reconcile and targets register.

## EBS PVC is Pending — **KUBECTL ADMIN HOST**

```bash
kubectl describe pvc uda-ebs-pvc
kubectl -n kube-system logs deployment/ebs-csi-controller -c ebs-plugin --tail=200
kubectl get csinode
kubectl describe pod uda-ebs-test
```

# Cleanup

Delete Kubernetes-managed ALBs and EBS volumes before deleting the VPC, or billable resources can remain.

## 1. Remove workloads and Helm releases — **KUBECTL ADMIN HOST**

```bash
./scripts/98-remove-kubernetes-workloads.sh
```

Wait and verify:

```bash
aws elbv2 describe-load-balancers \
  --query 'LoadBalancers[?contains(LoadBalancerName, `k8s-`) || contains(LoadBalancerName, `uda`)].[LoadBalancerName,DNSName]' \
  --output table
aws ec2 describe-volumes \
  --filters Name=tag:kubernetes.io/created-for/pvc/name,Values='*' \
  --query 'Volumes[].[VolumeId,State,Size]' --output table
```

## 2. Delete AWS infrastructure — **MAC**

```bash
./scripts/99-delete-aws-infrastructure.sh
```

# Production recommendations

For production, use private subnets, an internal API NLB, SSM/VPN/bastion access, immutable node images or Auto Scaling Groups, workload-specific IAM identities, trusted DNS/TLS, tested etcd backups, secret encryption, NetworkPolicies, admission controls, audit logging, separate workload node groups, S3-backed Mimir, centralized logging, cost controls, and a tested Kubernetes/add-on upgrade compatibility matrix.
