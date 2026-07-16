#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
source "$ROOT_DIR/uda-env.sh"

aws ec2 describe-instances \
  --filters Name=tag:kubernetes.io/cluster/uda,Values=owned Name=instance-state-name,Values=running \
  --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,PublicIpAddress,InstanceId]' \
  --output table --region "$AWS_REGION"

get_public_ip() {
  aws ec2 describe-instances --instance-ids "$1" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text --region "$AWS_REGION"
}
cat > "$ROOT_DIR/node-addresses.env" <<ENV
export CP1_PUBLIC=$(get_public_ip "$UDA_CP1_ID")
export CP2_PUBLIC=$(get_public_ip "$UDA_CP2_ID")
export CP3_PUBLIC=$(get_public_ip "$UDA_CP3_ID")
export WN1_PUBLIC=$(get_public_ip "$UDA_WN1_ID")
export WN2_PUBLIC=$(get_public_ip "$UDA_WN2_ID")
export WN3_PUBLIC=$(get_public_ip "$UDA_WN3_ID")
ENV
echo "Saved public IPs to $ROOT_DIR/node-addresses.env"
