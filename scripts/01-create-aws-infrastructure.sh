#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
[[ -f "$ROOT_DIR/config/cluster.env" ]] && source "$ROOT_DIR/config/cluster.env"

export AWS_REGION="${AWS_REGION:-us-east-1}"
PREFIX="${PREFIX:-uda}"
CLUSTER_NAME="${CLUSTER_NAME:-uda}"
VPC_CIDR="${VPC_CIDR:-10.20.0.0/16}"
SUBNET1_CIDR="${SUBNET1_CIDR:-10.20.1.0/24}"
SUBNET2_CIDR="${SUBNET2_CIDR:-10.20.2.0/24}"
SUBNET3_CIDR="${SUBNET3_CIDR:-10.20.3.0/24}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.large}"
ROOT_VOLUME_SIZE="${ROOT_VOLUME_SIZE:-40}"
KEY_NAME="${KEY_NAME:-uda-key}"
MY_IP="${MY_IP:-$(curl -fsS https://checkip.amazonaws.com | tr -d '\n')/32}"

for cmd in aws curl; do command -v "$cmd" >/dev/null || { echo "$cmd is required" >&2; exit 1; }; done
aws sts get-caller-identity >/dev/null

if ! aws ec2 describe-key-pairs --key-names "$KEY_NAME" --region "$AWS_REGION" >/dev/null 2>&1; then
  echo "AWS key pair '$KEY_NAME' does not exist. Create/import it first." >&2
  exit 1
fi

AMI_ID=$(aws ssm get-parameter \
  --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --query 'Parameter.Value' --output text --region "$AWS_REGION")
read -r AZ1 AZ2 AZ3 < <(aws ec2 describe-availability-zones \
  --filters Name=state,Values=available \
  --query 'AvailabilityZones[0:3].ZoneName' --output text --region "$AWS_REGION")
[[ -n "${AZ3:-}" ]] || { echo "Three Availability Zones are required." >&2; exit 1; }

VPC_ID=$(aws ec2 create-vpc --cidr-block "$VPC_CIDR" \
  --tag-specifications "ResourceType=vpc,Tags=[{Key=Name,Value=${PREFIX}-vpc},{Key=kubernetes.io/cluster/${CLUSTER_NAME},Value=owned}]" \
  --query Vpc.VpcId --output text --region "$AWS_REGION")
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-support '{"Value":true}' --region "$AWS_REGION"
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames '{"Value":true}' --region "$AWS_REGION"

IGW_ID=$(aws ec2 create-internet-gateway \
  --tag-specifications "ResourceType=internet-gateway,Tags=[{Key=Name,Value=${PREFIX}-igw}]" \
  --query InternetGateway.InternetGatewayId --output text --region "$AWS_REGION")
aws ec2 attach-internet-gateway --vpc-id "$VPC_ID" --internet-gateway-id "$IGW_ID" --region "$AWS_REGION"

create_subnet() {
  local cidr=$1 az=$2 name=$3
  aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$cidr" --availability-zone "$az" \
    --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=$name},{Key=kubernetes.io/cluster/${CLUSTER_NAME},Value=shared},{Key=kubernetes.io/role/elb,Value=1}]" \
    --query Subnet.SubnetId --output text --region "$AWS_REGION"
}
SUBNET1=$(create_subnet "$SUBNET1_CIDR" "$AZ1" "${PREFIX}-public-subnet-1")
SUBNET2=$(create_subnet "$SUBNET2_CIDR" "$AZ2" "${PREFIX}-public-subnet-2")
SUBNET3=$(create_subnet "$SUBNET3_CIDR" "$AZ3" "${PREFIX}-public-subnet-3")
for subnet in "$SUBNET1" "$SUBNET2" "$SUBNET3"; do
  aws ec2 modify-subnet-attribute --subnet-id "$subnet" --map-public-ip-on-launch --region "$AWS_REGION"
done

RT_ID=$(aws ec2 create-route-table --vpc-id "$VPC_ID" \
  --tag-specifications "ResourceType=route-table,Tags=[{Key=Name,Value=${PREFIX}-public-rt}]" \
  --query RouteTable.RouteTableId --output text --region "$AWS_REGION")
aws ec2 create-route --route-table-id "$RT_ID" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID" --region "$AWS_REGION" >/dev/null
for subnet in "$SUBNET1" "$SUBNET2" "$SUBNET3"; do
  aws ec2 associate-route-table --route-table-id "$RT_ID" --subnet-id "$subnet" --region "$AWS_REGION" >/dev/null
done

CP_SG=$(aws ec2 create-security-group --group-name "${PREFIX}-control-plane-sg" \
  --description 'UDA Kubernetes control planes' --vpc-id "$VPC_ID" \
  --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=${PREFIX}-control-plane-sg}]" \
  --query GroupId --output text --region "$AWS_REGION")
WN_SG=$(aws ec2 create-security-group --group-name "${PREFIX}-worker-sg" \
  --description 'UDA Kubernetes workers' --vpc-id "$VPC_ID" \
  --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=${PREFIX}-worker-sg}]" \
  --query GroupId --output text --region "$AWS_REGION")

for sg in "$CP_SG" "$WN_SG"; do
  aws ec2 authorize-security-group-ingress --group-id "$sg" --protocol tcp --port 22 --cidr "$MY_IP" --region "$AWS_REGION"
done
aws ec2 authorize-security-group-ingress --group-id "$CP_SG" --protocol tcp --port 6443 --cidr "$MY_IP" --region "$AWS_REGION"
aws ec2 authorize-security-group-ingress --group-id "$CP_SG" --protocol tcp --port 6443 --cidr "$VPC_CIDR" --region "$AWS_REGION" || true
aws ec2 authorize-security-group-ingress --group-id "$CP_SG" --protocol -1 --source-group "$CP_SG" --region "$AWS_REGION"
aws ec2 authorize-security-group-ingress --group-id "$CP_SG" --protocol -1 --source-group "$WN_SG" --region "$AWS_REGION"
aws ec2 authorize-security-group-ingress --group-id "$WN_SG" --protocol -1 --source-group "$CP_SG" --region "$AWS_REGION"
aws ec2 authorize-security-group-ingress --group-id "$WN_SG" --protocol -1 --source-group "$WN_SG" --region "$AWS_REGION"
# Rancher demo NodePort and application NodePort range from administrator IP.
aws ec2 authorize-security-group-ingress --group-id "$WN_SG" --protocol tcp --port 30000-32767 --cidr "$MY_IP" --region "$AWS_REGION"

ROLE_NAME="${PREFIX}-kubernetes-node-role"
PROFILE_NAME="${PREFIX}-kubernetes-node-profile"
POLICY_NAME="${PREFIX}-kubernetes-node-policy"
aws iam create-role --role-name "$ROLE_NAME" --assume-role-policy-document "file://$ROOT_DIR/policies/node-trust-policy.json" >/dev/null 2>&1 || true

# Minimal base policy for discovery and EBS. The official LBC policy is attached later by script 07.
cat > "$ROOT_DIR/policies/generated-node-policy.json" <<POLICY
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":["ec2:Describe*","elasticloadbalancing:Describe*"],"Resource":"*"},
 {"Effect":"Allow","Action":["ec2:CreateVolume","ec2:DeleteVolume","ec2:AttachVolume","ec2:DetachVolume","ec2:ModifyVolume","ec2:CreateSnapshot","ec2:DeleteSnapshot","ec2:CreateTags","ec2:DeleteTags"],"Resource":"*"}
]}
POLICY
POLICY_ARN=$(aws iam create-policy --policy-name "$POLICY_NAME" --policy-document "file://$ROOT_DIR/policies/generated-node-policy.json" --query Policy.Arn --output text 2>/dev/null || aws iam list-policies --scope Local --query "Policies[?PolicyName=='$POLICY_NAME'].Arn|[0]" --output text)
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN"
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy
aws iam create-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null 2>&1 || true
aws iam add-role-to-instance-profile --instance-profile-name "$PROFILE_NAME" --role-name "$ROLE_NAME" >/dev/null 2>&1 || true
sleep 10

launch() {
  local name=$1 subnet=$2 ip=$3 sg=$4 role=$5
  aws ec2 run-instances --image-id "$AMI_ID" --instance-type "$INSTANCE_TYPE" \
    --key-name "$KEY_NAME" --subnet-id "$subnet" --private-ip-address "$ip" \
    --security-group-ids "$sg" --iam-instance-profile Name="$PROFILE_NAME" \
    --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2 \
    --block-device-mappings "[{\"DeviceName\":\"/dev/xvda\",\"Ebs\":{\"VolumeSize\":${ROOT_VOLUME_SIZE},\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}]" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$name},{Key=kubernetes.io/cluster/${CLUSTER_NAME},Value=owned},{Key=uda-role,Value=$role}]" \
    "ResourceType=volume,Tags=[{Key=Name,Value=$name-root},{Key=kubernetes.io/cluster/${CLUSTER_NAME},Value=owned}]" \
    --query 'Instances[0].InstanceId' --output text --region "$AWS_REGION"
}

CP1=$(launch "${PREFIX}-cp1" "$SUBNET1" 10.20.1.10 "$CP_SG" control-plane)
CP2=$(launch "${PREFIX}-cp2" "$SUBNET2" 10.20.2.10 "$CP_SG" control-plane)
CP3=$(launch "${PREFIX}-cp3" "$SUBNET3" 10.20.3.10 "$CP_SG" control-plane)
WN1=$(launch "${PREFIX}-wn1" "$SUBNET1" 10.20.1.21 "$WN_SG" worker)
WN2=$(launch "${PREFIX}-wn2" "$SUBNET2" 10.20.2.21 "$WN_SG" worker)
WN3=$(launch "${PREFIX}-wn3" "$SUBNET3" 10.20.3.21 "$WN_SG" worker)
aws ec2 wait instance-running --instance-ids "$CP1" "$CP2" "$CP3" "$WN1" "$WN2" "$WN3" --region "$AWS_REGION"

NLB_ARN=$(aws elbv2 create-load-balancer --name "${PREFIX}-api-nlb" --type network --scheme internet-facing \
  --subnets "$SUBNET1" "$SUBNET2" "$SUBNET3" \
  --tags Key=Name,Value="${PREFIX}-api-nlb" Key=kubernetes.io/cluster/"${CLUSTER_NAME}",Value=owned \
  --query LoadBalancers[0].LoadBalancerArn --output text --region "$AWS_REGION")
TG_ARN=$(aws elbv2 create-target-group --name "${PREFIX}-api-tg" --protocol TCP --port 6443 \
  --vpc-id "$VPC_ID" --target-type instance --health-check-protocol TCP --health-check-port 6443 \
  --query TargetGroups[0].TargetGroupArn --output text --region "$AWS_REGION")
aws elbv2 register-targets --target-group-arn "$TG_ARN" --targets Id="$CP1",Port=6443 Id="$CP2",Port=6443 Id="$CP3",Port=6443 --region "$AWS_REGION"
aws elbv2 create-listener --load-balancer-arn "$NLB_ARN" --protocol TCP --port 6443 --default-actions Type=forward,TargetGroupArn="$TG_ARN" --region "$AWS_REGION" >/dev/null
NLB_DNS=$(aws elbv2 describe-load-balancers --load-balancer-arns "$NLB_ARN" --query 'LoadBalancers[0].DNSName' --output text --region "$AWS_REGION")

cat > "$ROOT_DIR/uda-env.sh" <<ENV
export AWS_REGION=$AWS_REGION
export UDA_VPC_ID=$VPC_ID
export UDA_CP_SG=$CP_SG
export UDA_WN_SG=$WN_SG
export UDA_SUBNET1=$SUBNET1
export UDA_SUBNET2=$SUBNET2
export UDA_SUBNET3=$SUBNET3
export UDA_CP1_ID=$CP1
export UDA_CP2_ID=$CP2
export UDA_CP3_ID=$CP3
export UDA_WN1_ID=$WN1
export UDA_WN2_ID=$WN2
export UDA_WN3_ID=$WN3
export UDA_NLB_ARN=$NLB_ARN
export UDA_TG_ARN=$TG_ARN
export UDA_API_ENDPOINT=$NLB_DNS:6443
ENV

echo "Infrastructure created."
echo "API endpoint: $NLB_DNS:6443"
echo "Environment file: $ROOT_DIR/uda-env.sh"
