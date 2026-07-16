#!/usr/bin/env bash
set -Eeuo pipefail

NODE_NAME=${1:?Usage: sudo bash 02-common-node-setup.sh <hostname>}
K8S_MINOR="${K8S_MINOR:-v1.34}"

echo "=== Preparing $NODE_NAME ==="

hostnamectl set-hostname "$NODE_NAME"

dnf update -y

dnf install -y \
  containerd \
  iproute-tc \
  conntrack-tools \
  socat \
  ebtables \
  ethtool \
  wget \
  jq \
  tar \
  gzip

# Amazon Linux 2023 includes curl-minimal by default.
command -v curl >/dev/null || dnf install -y curl-minimal

swapoff -a
sed -ri '/\sswap\s/s/^/#/' /etc/fstab

cat >/etc/modules-load.d/k8s.conf <<EOF
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

cat >/etc/sysctl.d/99-kubernetes-cri.conf <<EOF
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF

sysctl --system

mkdir -p /etc/containerd
containerd config default >/etc/containerd/config.toml

sed -i \
  's/SystemdCgroup = false/SystemdCgroup = true/' \
  /etc/containerd/config.toml

systemctl enable --now containerd

cat >/etc/yum.repos.d/kubernetes.repo <<EOF
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF

dnf install -y \
  kubelet \
  kubeadm \
  kubectl \
  cri-tools \
  kubernetes-cni \
  --disableexcludes=kubernetes

systemctl enable --now kubelet

cat >/etc/hosts <<EOF
127.0.0.1 localhost
10.20.1.10 uda-cp1
10.20.2.10 uda-cp2
10.20.3.10 uda-cp3
10.20.1.21 uda-wn1
10.20.2.21 uda-wn2
10.20.3.21 uda-wn3
EOF

crictl config \
  --set runtime-endpoint=unix:///run/containerd/containerd.sock \
  --set image-endpoint=unix:///run/containerd/containerd.sock

echo
echo "=== $NODE_NAME prepared successfully ==="
hostname
kubeadm version -o short
systemctl is-active containerd
sysctl net.ipv4.ip_forward
grep -n SystemdCgroup /etc/containerd/config.toml
