#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"
source "$ROOT_DIR/uda-env.sh"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/uda-config}"

helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ --force-update
helm repo add jetstack https://charts.jetstack.io --force-update
helm repo add rancher-stable https://releases.rancher.com/server-charts/stable --force-update
helm repo add eks https://aws.github.io/eks-charts --force-update
helm repo add aws-ebs-csi-driver https://kubernetes-sigs.github.io/aws-ebs-csi-driver --force-update
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm repo add grafana https://grafana.github.io/helm-charts --force-update
helm repo update

helm upgrade --install metrics-server metrics-server/metrics-server \
  --namespace kube-system \
  --set 'args[0]=--kubelet-insecure-tls' \
  --set 'args[1]=--kubelet-preferred-address-types=InternalIP,Hostname,ExternalIP'

helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager --create-namespace --set crds.enabled=true

RANCHER_BOOTSTRAP_PASSWORD="${RANCHER_BOOTSTRAP_PASSWORD:-ChangeMe-Strong-Password}"
helm upgrade --install rancher rancher-stable/rancher \
  --namespace cattle-system --create-namespace \
  --set hostname=rancher.uda.local \
  --set bootstrapPassword="$RANCHER_BOOTSTRAP_PASSWORD" \
  --set replicas=3 \
  --set ingress.enabled=false
kubectl -n cattle-system patch svc rancher -p '{"spec":{"type":"NodePort"}}'

# Attach the official AWS Load Balancer Controller policy to the EC2 node role.
LBC_POLICY_FILE="$ROOT_DIR/policies/AWSLoadBalancerControllerIAMPolicy.json"
curl -fsSL -o "$LBC_POLICY_FILE" https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/main/docs/install/iam_policy.json
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LBC_POLICY_ARN=$(aws iam create-policy --policy-name uda-AWSLoadBalancerControllerIAMPolicy --policy-document "file://$LBC_POLICY_FILE" --query Policy.Arn --output text 2>/dev/null || echo "arn:aws:iam::$ACCOUNT_ID:policy/uda-AWSLoadBalancerControllerIAMPolicy")
aws iam attach-role-policy --role-name uda-kubernetes-node-role --policy-arn "$LBC_POLICY_ARN"

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName=uda \
  --set region="$AWS_REGION" \
  --set vpcId="$UDA_VPC_ID" \
  --set serviceAccount.create=true \
  --set enableServiceMutatorWebhook=false

# Corrected from the validation appendix: do not set controller.hostNetwork=true.
helm upgrade --install aws-ebs-csi-driver aws-ebs-csi-driver/aws-ebs-csi-driver \
  --namespace kube-system \
  --set controller.region="$AWS_REGION"

kubectl apply -f "$ROOT_DIR/manifests/12-ebs-test.yaml"
helm upgrade --install uda-monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring --create-namespace \
  -f "$ROOT_DIR/helm-values/monitoring-values.yaml"

helm upgrade --install uda-mimir grafana/mimir-distributed \
  --namespace mimir --create-namespace \
  -f "$ROOT_DIR/helm-values/mimir-values.yaml" \
  --timeout 20m

echo "Add-ons installed. Run scripts/09-configure-mimir.sh after Mimir and Prometheus are Ready."
