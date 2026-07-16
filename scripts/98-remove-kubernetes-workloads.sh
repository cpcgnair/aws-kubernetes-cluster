#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/uda-config}"
kubectl delete -f "$ROOT_DIR/manifests/11-alb-demo.yaml" --ignore-not-found
kubectl delete -f "$ROOT_DIR/manifests/12-ebs-test.yaml" --ignore-not-found
helm uninstall uda-mimir -n mimir || true
helm uninstall uda-monitoring -n monitoring || true
helm uninstall rancher -n cattle-system || true
helm uninstall aws-ebs-csi-driver -n kube-system || true
helm uninstall aws-load-balancer-controller -n kube-system || true
helm uninstall cert-manager -n cert-manager || true
helm uninstall metrics-server -n kube-system || true
echo "Wait for Kubernetes-created ALBs and EBS volumes to be deleted before deleting the VPC."
