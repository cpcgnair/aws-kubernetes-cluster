#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"
source "$ROOT_DIR/node-addresses.env"
KEY_NAME="${KEY_NAME:-uda-key}"
SSH_USER="${SSH_USER:-ec2-user}"
KEY_PATH="${KEY_PATH:-$ROOT_DIR/$KEY_NAME}"
[[ -f "$KEY_PATH" ]] || { echo "SSH private key missing: $KEY_PATH" >&2; exit 1; }

for pair in \
  "uda-cp1:$CP1_PUBLIC" "uda-cp2:$CP2_PUBLIC" "uda-cp3:$CP3_PUBLIC" \
  "uda-wn1:$WN1_PUBLIC" "uda-wn2:$WN2_PUBLIC" "uda-wn3:$WN3_PUBLIC"; do
  name=${pair%%:*}; ip=${pair##*:}
  echo "Preparing $name ($ip)"
  scp -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SCRIPT_DIR/02-common-node-setup.sh" "$SSH_USER@$ip:/tmp/"
  ssh -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SSH_USER@$ip" \
    "sudo K8S_MINOR='${K8S_MINOR:-v1.34}' bash /tmp/02-common-node-setup.sh '$name'"
done
