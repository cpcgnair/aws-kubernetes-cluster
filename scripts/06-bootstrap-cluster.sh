#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"
source "$ROOT_DIR/uda-env.sh"
source "$ROOT_DIR/node-addresses.env"
KEY_NAME="${KEY_NAME:-uda-key}"
SSH_USER="${SSH_USER:-ec2-user}"
KEY_PATH="${KEY_PATH:-$ROOT_DIR/$KEY_NAME}"
CALICO_VERSION="${CALICO_VERSION:-v3.30.3}"

"$SCRIPT_DIR/05-render-kubeadm-config.sh"
scp -o StrictHostKeyChecking=no -i "$KEY_PATH" "$ROOT_DIR/rendered/03-kubeadm-init.yaml" "$SSH_USER@$CP1_PUBLIC:/tmp/"

ssh -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SSH_USER@$CP1_PUBLIC" \
  "sudo kubeadm init --config /tmp/03-kubeadm-init.yaml --upload-certs | tee /tmp/kubeadm-init.out; mkdir -p \$HOME/.kube; sudo cp -f /etc/kubernetes/admin.conf \$HOME/.kube/config; sudo chown \$(id -u):\$(id -g) \$HOME/.kube/config"

WORKER_JOIN=$(ssh -i "$KEY_PATH" "$SSH_USER@$CP1_PUBLIC" 'sudo kubeadm token create --print-join-command')
CERT_KEY=$(ssh -i "$KEY_PATH" "$SSH_USER@$CP1_PUBLIC" "sudo kubeadm init phase upload-certs --upload-certs | tail -n1")
CONTROL_JOIN="$WORKER_JOIN --control-plane --certificate-key $CERT_KEY --cri-socket unix:///run/containerd/containerd.sock"
WORKER_JOIN="$WORKER_JOIN --cri-socket unix:///run/containerd/containerd.sock"

for ip in "$CP2_PUBLIC" "$CP3_PUBLIC"; do
  ssh -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SSH_USER@$ip" "sudo $CONTROL_JOIN"
done
for ip in "$WN1_PUBLIC" "$WN2_PUBLIC" "$WN3_PUBLIC"; do
  ssh -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SSH_USER@$ip" "sudo $WORKER_JOIN"
done

ssh -i "$KEY_PATH" "$SSH_USER@$CP1_PUBLIC" \
  "kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/tigera-operator.yaml; curl -fsSLo /tmp/custom-resources.yaml https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/custom-resources.yaml; kubectl create -f /tmp/custom-resources.yaml"

echo "Cluster bootstrapped. Wait for Calico and all nodes to become Ready."
