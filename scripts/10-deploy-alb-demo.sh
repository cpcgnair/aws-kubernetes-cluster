#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/uda-config}"
kubectl apply -f "$ROOT_DIR/manifests/11-alb-demo.yaml"
kubectl get ingress uda-web -w
