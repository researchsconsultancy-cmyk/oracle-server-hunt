#!/usr/bin/env bash
set -euo pipefail

: "${COMPARTMENT:?set COMPARTMENT to the tenancy OCID}"

NAME=web-server
VCN_NAME=web-vcn
SUBNET_NAME=web-subnet
SHAPE=VM.Standard.A1.Flex
SIZES=("2 12" "1 6")
BOOT_GB=100
ROOT=$(cd "$(dirname "$0")/.." && pwd)

first() {
  local value
  value=$("$@" 2>/dev/null || true)
  [[ "$value" == "null" ]] && value=""
  printf '%s' "$value"
}

existing=$(first oci compute instance list -c "$COMPARTMENT" --display-name "$NAME" \
  --query 'data[?"lifecycle-state"!=`TERMINATED`] | [0].id' --raw-output)
if [[ -n "$existing" ]]; then
  echo "Instance $NAME already exists: $existing"
  echo "exists=$existing" >>"${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi

vcn=$(first oci network vcn list -c "$COMPARTMENT" --display-name "$VCN_NAME" \
  --lifecycle-state AVAILABLE --query 'data[0].id' --raw-output)
if [[ -z "$vcn" ]]; then
  vcn=$(oci network vcn create -c "$COMPARTMENT" --display-name "$VCN_NAME" \
    --cidr-blocks '["10.0.0.0/16"]' --dns-label web \
    --wait-for-state AVAILABLE --query 'data.id' --raw-output)
fi

igw=$(first oci network internet-gateway list -c "$COMPARTMENT" --vcn-id "$vcn" \
  --query 'data[0].id' --raw-output)
if [[ -z "$igw" ]]; then
  igw=$(oci network internet-gateway create -c "$COMPARTMENT" --vcn-id "$vcn" \
    --is-enabled true --display-name web-igw \
    --wait-for-state AVAILABLE --query 'data.id' --raw-output)
fi

route_table=$(oci network vcn get --vcn-id "$vcn" --query 'data."default-route-table-id"' --raw-output)
oci network route-table update --rt-id "$route_table" --force \
  --route-rules "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$igw\"}]" >/dev/null

security_list=$(oci network vcn get --vcn-id "$vcn" --query 'data."default-security-list-id"' --raw-output)
oci network security-list update --security-list-id "$security_list" --force \
  --ingress-security-rules "file://$ROOT/scripts/ingress.json" \
  --egress-security-rules '[{"destination":"0.0.0.0/0","protocol":"all"}]' >/dev/null

subnet=$(first oci network subnet list -c "$COMPARTMENT" --vcn-id "$vcn" --display-name "$SUBNET_NAME" \
  --query 'data[0].id' --raw-output)
if [[ -z "$subnet" ]]; then
  subnet=$(oci network subnet create -c "$COMPARTMENT" --vcn-id "$vcn" --display-name "$SUBNET_NAME" \
    --cidr-block 10.0.0.0/24 --dns-label pub \
    --wait-for-state AVAILABLE --query 'data.id' --raw-output)
fi

ad=$(oci iam availability-domain list -c "$COMPARTMENT" --query 'data[0].name' --raw-output)

image=$(oci compute image list -c "$COMPARTMENT" --operating-system "Canonical Ubuntu" \
  --operating-system-version "24.04" --shape "$SHAPE" --sort-by TIMECREATED --sort-order DESC \
  --query "data[?!contains(\"display-name\", 'Minimal')] | [0].id" --raw-output)

for size in "${SIZES[@]}"; do
  read -r ocpus memory <<<"$size"
  echo "Trying $ocpus OCPU / $memory GB"
  if result=$(oci compute instance launch -c "$COMPARTMENT" \
      --availability-domain "$ad" --display-name "$NAME" \
      --shape "$SHAPE" --shape-config "{\"ocpus\":$ocpus,\"memoryInGBs\":$memory}" \
      --image-id "$image" --boot-volume-size-in-gbs "$BOOT_GB" \
      --subnet-id "$subnet" --assign-public-ip true \
      --ssh-authorized-keys-file "$ROOT/ssh/oracle_crotich.pub" \
      --user-data-file "$ROOT/scripts/cloud-init.yaml" \
      --wait-for-state RUNNING --max-wait-seconds 900 \
      --query 'data.id' --raw-output 2>&1); then
    instance=$(tail -n 1 <<<"$result")
    ip=$(oci compute instance list-vnics --instance-id "$instance" \
      --query 'data[0]."public-ip"' --raw-output)
    echo "Created $NAME ($ocpus OCPU / $memory GB) at $ip"
    {
      echo "ip=$ip"
      echo "size=$ocpus OCPU / $memory GB"
    } >>"${GITHUB_OUTPUT:-/dev/null}"
    exit 0
  fi
  if grep -qiE 'capacity|TooManyRequests' <<<"$result"; then
    echo "No capacity at $ocpus OCPU / $memory GB"
    continue
  fi
  echo "$result" >&2
  exit 1
done

echo "No capacity this run"
