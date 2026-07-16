#!/usr/bin/env bash
set -Eeuo pipefail
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/uda-config}"

echo '=== Nodes ==='
kubectl get nodes -o wide
echo '=== System pods ==='
kubectl get pods -A
echo '=== Storage ==='
kubectl get storageclass
kubectl get pvc -A
echo '=== Ingress ==='
kubectl get ingress -A
echo '=== Resource metrics ==='
kubectl top nodes || true
echo '=== Core add-ons ==='
kubectl -n cattle-system get deploy,pods,svc || true
kubectl -n kube-system get deploy aws-load-balancer-controller ebs-csi-controller || true
kubectl -n monitoring get pods,pvc || true
kubectl -n mimir get pods,pvc || true
