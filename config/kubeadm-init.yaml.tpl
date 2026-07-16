apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: 10.20.1.10
  bindPort: 6443
nodeRegistration:
  name: uda-cp1
  criSocket: unix:///run/containerd/containerd.sock
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
clusterName: __CLUSTER_NAME__
controlPlaneEndpoint: "__API_ENDPOINT__"
networking:
  podSubnet: __POD_CIDR__
  serviceSubnet: __SERVICE_CIDR__
apiServer:
  certSANs:
    - uda-cp1
    - uda-cp2
    - uda-cp3
    - 10.20.1.10
    - 10.20.2.10
    - 10.20.3.10
    - __API_DNS__
controllerManager: {}
scheduler: {}
---
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
cgroupDriver: systemd
