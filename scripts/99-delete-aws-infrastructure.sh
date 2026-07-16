#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
source "$ROOT_DIR/uda-env.sh"

NLB_ARN=${UDA_NLB_ARN:-$(aws elbv2 describe-load-balancers --names uda-api-nlb --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null || true)}
TG_ARN=${UDA_TG_ARN:-$(aws elbv2 describe-target-groups --names uda-api-tg --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null || true)}
[[ -n "$NLB_ARN" && "$NLB_ARN" != None ]] && aws elbv2 delete-load-balancer --load-balancer-arn "$NLB_ARN" || true
sleep 30
[[ -n "$TG_ARN" && "$TG_ARN" != None ]] && aws elbv2 delete-target-group --target-group-arn "$TG_ARN" || true

aws ec2 terminate-instances --instance-ids "$UDA_CP1_ID" "$UDA_CP2_ID" "$UDA_CP3_ID" "$UDA_WN1_ID" "$UDA_WN2_ID" "$UDA_WN3_ID" >/dev/null || true
aws ec2 wait instance-terminated --instance-ids "$UDA_CP1_ID" "$UDA_CP2_ID" "$UDA_CP3_ID" "$UDA_WN1_ID" "$UDA_WN2_ID" "$UDA_WN3_ID" || true

RT_ID=$(aws ec2 describe-route-tables --filters Name=vpc-id,Values="$UDA_VPC_ID" Name=tag:Name,Values=uda-public-rt --query 'RouteTables[0].RouteTableId' --output text)
if [[ "$RT_ID" != None ]]; then
  for association in $(aws ec2 describe-route-tables --route-table-ids "$RT_ID" --query 'RouteTables[0].Associations[?Main==`false`].RouteTableAssociationId' --output text); do
    aws ec2 disassociate-route-table --association-id "$association" || true
  done
  aws ec2 delete-route-table --route-table-id "$RT_ID" || true
fi
for subnet in "$UDA_SUBNET1" "$UDA_SUBNET2" "$UDA_SUBNET3"; do aws ec2 delete-subnet --subnet-id "$subnet" || true; done
aws ec2 delete-security-group --group-id "$UDA_WN_SG" || true
aws ec2 delete-security-group --group-id "$UDA_CP_SG" || true
IGW_ID=$(aws ec2 describe-internet-gateways --filters Name=attachment.vpc-id,Values="$UDA_VPC_ID" --query 'InternetGateways[0].InternetGatewayId' --output text)
if [[ "$IGW_ID" != None ]]; then
  aws ec2 detach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$UDA_VPC_ID" || true
  aws ec2 delete-internet-gateway --internet-gateway-id "$IGW_ID" || true
fi
aws ec2 delete-vpc --vpc-id "$UDA_VPC_ID" || true

ROLE_NAME=uda-kubernetes-node-role
PROFILE_NAME=uda-kubernetes-node-profile
for POLICY_ARN in $(aws iam list-attached-role-policies --role-name "$ROLE_NAME" --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null); do
  aws iam detach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN" || true
done
aws iam remove-role-from-instance-profile --instance-profile-name "$PROFILE_NAME" --role-name "$ROLE_NAME" || true
aws iam delete-instance-profile --instance-profile-name "$PROFILE_NAME" || true
aws iam delete-role --role-name "$ROLE_NAME" || true
for policy_name in uda-kubernetes-node-policy uda-AWSLoadBalancerControllerIAMPolicy; do
  arn=$(aws iam list-policies --scope Local --query "Policies[?PolicyName=='$policy_name'].Arn|[0]" --output text)
  [[ "$arn" != None ]] && aws iam delete-policy --policy-arn "$arn" || true
done
aws ec2 delete-key-pair --key-name uda-key || true

echo 'UDA AWS infrastructure deleted.'
