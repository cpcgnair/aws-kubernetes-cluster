#!/usr/bin/env bash
set -Eeuo pipefail

required=(aws ssh scp kubectl helm jq curl sed)
missing=()
for cmd in "${required[@]}"; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
if ((${#missing[@]})); then
  printf 'Missing commands: %s\n' "${missing[*]}" >&2
  exit 1
fi

: "${AWS_PROFILE:=uda-admin}"
: "${AWS_REGION:=us-east-1}"
export AWS_PROFILE AWS_REGION

aws sts get-caller-identity >/dev/null
aws ec2 describe-regions --region-names "$AWS_REGION" >/dev/null

echo "Prerequisites passed."
echo "AWS profile: $AWS_PROFILE"
echo "AWS region : $AWS_REGION"
