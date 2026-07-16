#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"
source "$ROOT_DIR/node-addresses.env"
KEY_NAME="${KEY_NAME:-uda-key}"
SSH_USER="${SSH_USER:-ec2-user}"
KEY_PATH="${KEY_PATH:-$ROOT_DIR/$KEY_NAME}"
mkdir -p "$HOME/.kube"
scp -i "$KEY_PATH" "$SSH_USER@$CP1_PUBLIC:/home/$SSH_USER/.kube/config" "$HOME/.kube/uda-config"
chmod 600 "$HOME/.kube/uda-config"
export KUBECONFIG="$HOME/.kube/uda-config"
kubectl config rename-context kubernetes-admin@uda uda-admin 2>/dev/null || true
kubectl get nodes -o wide
cat <<MSG
Add this to your shell session:
  export KUBECONFIG=$HOME/.kube/uda-config
MSG
