#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"
source "$ROOT_DIR/uda-env.sh"
mkdir -p "$ROOT_DIR/rendered"
API_DNS=${UDA_API_ENDPOINT%%:*}
sed \
  -e "s|__CLUSTER_NAME__|${CLUSTER_NAME:-uda}|g" \
  -e "s|__API_ENDPOINT__|$UDA_API_ENDPOINT|g" \
  -e "s|__API_DNS__|$API_DNS|g" \
  -e "s|__POD_CIDR__|${POD_CIDR:-192.168.0.0/16}|g" \
  -e "s|__SERVICE_CIDR__|${SERVICE_CIDR:-10.96.0.0/12}|g" \
  "$ROOT_DIR/config/kubeadm-init.yaml.tpl" > "$ROOT_DIR/rendered/03-kubeadm-init.yaml"
echo "Rendered $ROOT_DIR/rendered/03-kubeadm-init.yaml"
