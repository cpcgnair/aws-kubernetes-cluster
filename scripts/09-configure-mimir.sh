#!/usr/bin/env bash
set -Eeuo pipefail
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/uda-config}"
PROM_CR=$(kubectl get prometheus -n monitoring -o jsonpath='{.items[0].metadata.name}')
[[ -n "$PROM_CR" ]] || { echo "No Prometheus CR found in namespace monitoring" >&2; exit 1; }
kubectl -n monitoring patch prometheus "$PROM_CR" --type merge -p \
'{"spec":{"remoteWrite":[{"url":"http://uda-mimir-gateway.mimir.svc:80/api/v1/push","headers":{"X-Scope-OrgID":"uda"}}]}}'
echo "Configured remote_write on Prometheus CR: $PROM_CR"
