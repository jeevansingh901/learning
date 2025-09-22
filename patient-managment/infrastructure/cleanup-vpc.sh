#!/usr/bin/env bash
# cleanup-vpc.sh
# Safely remove a VPC and its dependent resources (LocalStack/AWS).
# Usage: ./cleanup-vpc.sh <VPC_ID> [--endpoint http://localhost:4566]

set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <VPC_ID> [--endpoint http://localhost:4566]"
  exit 1
fi

VPC_ID="$1"; shift || true
ENDPOINT=""

# optional --endpoint flag
if [[ "${1:-}" == "--endpoint" && -n "${2:-}" ]]; then
  ENDPOINT="--endpoint-url=$2"
  shift 2
fi

AWS="aws ${ENDPOINT}"

say() { printf "\n▶ %s\n" "$*"; }
ok()  { printf "   ✓ %s\n" "$*"; }
skip(){ printf "   • %s\n" "$*"; }

# Ensure VPC exists
say "Checking VPC $VPC_ID"
if ! $AWS ec2 describe-vpcs --vpc-ids "$VPC_ID" --query 'Vpcs[0].VpcId' --output text >/dev/null 2>&1; then
  echo "VPC $VPC_ID not found."
  exit 0
fi
ok "VPC found"

# 1) Detach & delete Internet Gateways
say "Detaching and deleting Internet Gateways"
IGWS=$($AWS ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=$VPC_ID" \
  --query 'InternetGateways[].InternetGatewayId' --output text)
if [[ -n "${IGWS// }" ]]; then
  for igw in $IGWS; do
    $AWS ec2 detach-internet-gateway --internet-gateway-id "$igw" --vpc-id "$VPC_ID" || true
    $AWS ec2 delete-internet-gateway --internet-gateway-id "$igw" || true
    ok "Deleted IGW $igw"
  done
else
  skip "No IGWs"
fi

# 2) Delete NAT Gateways (if any)
say "Deleting NAT Gateways"
NGWS=$($AWS ec2 describe-nat-gateways \
  --filter "Name=vpc-id,Values=$VPC_ID" \
  --query 'NatGateways[].NatGatewayId' --output text 2>/dev/null || true)
if [[ -n "${NGWS// }" ]]; then
  for ngw in $NGWS; do
    $AWS ec2 delete-nat-gateway --nat-gateway-id "$ngw" || true
    ok "Delete requested for NAT GW $ngw"
  done
  # In AWS you might wait for deletion; LocalStack is immediate.
else
  skip "No NAT GWs"
fi

# 3) Delete VPC endpoints
say "Deleting VPC Endpoints"
VPCE=$($AWS ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'VpcEndpoints[].VpcEndpointId' --output text 2>/dev/null || true)
if [[ -n "${VPCE// }" ]]; then
  $AWS ec2 delete-vpc-endpoints --vpc-endpoint-ids $VPCE || true
  ok "Deleted VPC endpoints: $VPCE"
else
  skip "No VPC endpoints"
fi

# 4) Delete Load Balancers (ELBv2) in the VPC (LocalStack keeps none by default, but just in case)
say "Deleting ELBv2 Load Balancers"
LBS=$($AWS elbv2 describe-load-balancers \
  --query "LoadBalancers[?VpcId=='$VPC_ID'].LoadBalancerArn" --output text 2>/dev/null || true)
if [[ -n "${LBS// }" ]]; then
  for lb in $LBS; do
    $AWS elbv2 delete-load-balancer --load-balancer-arn "$lb" || true
    ok "Deleted LB $lb"
  done
else
  skip "No ELBv2 load balancers"
fi

# 5) Disassociate & delete route tables (skip the main RT association; delete non-main RTs)
say "Disassociating & deleting non-main Route Tables"
RT_IDS=$($AWS ec2 describe-route-tables \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'RouteTables[].{Id:RouteTableId,Assoc:Associations}' --output json)

# Extract non-main association IDs & non-main route table IDs
ASSOC_IDS=$(echo "$RT_IDS" | python - <<'PY'
import sys,json
data=json.load(sys.stdin)
out=[]
for rt in data:
  for a in rt.get("Assoc",[]) or []:
    if not a.get("Main") and a.get("RouteTableAssociationId"):
      out.append(a["RouteTableAssociationId"])
print(" ".join(out))
PY
)

NON_MAIN_RTS=$(echo "$RT_IDS" | python - <<'PY'
import sys,json
data=json.load(sys.stdin)
print(" ".join(r["Id"] for r in data if not any((a.get("Main") for a in (r.get("Assoc") or [])))))
PY
)

if [[ -n "${ASSOC_IDS// }" ]]; then
  for assoc in $ASSOC_IDS; do
    $AWS ec2 disassociate-route-table --association-id "$assoc" || true
    ok "Disassociated $assoc"
  done
else
  skip "No non-main RT associations"
fi

if [[ -n "${NON_MAIN_RTS// }" ]]; then
  for rtb in $NON_MAIN_RTS; do
    $AWS ec2 delete-route-table --route-table-id "$rtb" || true
    ok "Deleted RT $rtb"
  done
else
  skip "No non-main route tables"
fi

# 6) Delete Network Interfaces
say "Deleting Network Interfaces"
ENIS=$($AWS ec2 describe-network-interfaces \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'NetworkInterfaces[].NetworkInterfaceId' --output text)
if [[ -n "${ENIS// }" ]]; then
  for eni in $ENIS; do
    # Try detach if attached
    ATTACH_ID=$($AWS ec2 describe-network-interfaces --network-interface-ids "$eni" \
      --query 'NetworkInterfaces[0].Attachment.AttachmentId' --output text 2>/dev/null || true)
    if [[ "$ATTACH_ID" != "None" && -n "${ATTACH_ID// }" ]]; then
      $AWS ec2 detach-network-interface --attachment-id "$ATTACH_ID" || true
    fi
    $AWS ec2 delete-network-interface --network-interface-id "$eni" || true
    ok "Deleted ENI $eni"
  done
else
  skip "No ENIs"
fi

# 7) Delete Subnets
say "Deleting Subnets"
SUBNETS=$($AWS ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'Subnets[].SubnetId' --output text)
if [[ -n "${SUBNETS// }" ]]; then
  for sn in $SUBNETS; do
    $AWS ec2 delete-subnet --subnet-id "$sn" || true
    ok "Deleted subnet $sn"
  done
else
  skip "No subnets"
fi

# 8) Delete Security Groups (exclude default)
say "Deleting Security Groups (non-default)"
SGS=$($AWS ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query "SecurityGroups[?GroupName!='default'].GroupId" --output text)
if [[ -n "${SGS// }" ]]; then
  for sg in $SGS; do
    # Remove any self-referencing rules first (best effort)
    IN_RULE_IDS=$($AWS ec2 describe-security-group-rules \
      --filters "Name=group-id,Values=$sg" \
      --query "SecurityGroupRules[?IsEgress==\`false\`].SecurityGroupRuleId" --output text 2>/dev/null || true)
    if [[ -n "${IN_RULE_IDS// }" ]]; then
      $AWS ec2 revoke-security-group-ingress --group-id "$sg" --security-group-rule-ids $IN_RULE_IDS || true
    fi
    OUT_RULE_IDS=$($AWS ec2 describe-security-group-rules \
      --filters "Name=group-id,Values=$sg" \
      --query "SecurityGroupRules[?IsEgress==\`true\`].SecurityGroupRuleId" --output text 2>/dev/null || true)
    if [[ -n "${OUT_RULE_IDS// }" ]]; then
      $AWS ec2 revoke-security-group-egress --group-id "$sg" --security-group-rule-ids $OUT_RULE_IDS || true
    fi
    $AWS ec2 delete-security-group --group-id "$sg" || true
    ok "Deleted SG $sg"
  done
else
  skip "No non-default security groups"
fi

# 9) Release any unassociated EIPs (cannot filter by VPC reliably; best-effort)
say "Releasing unassociated Elastic IPs"
EIPS=$($AWS ec2 describe-addresses \
  --query "Addresses[?(!not_null(AssociationId))].AllocationId" --output text 2>/dev/null || true)
if [[ -n "${EIPS// }" ]]; then
  for eip in $EIPS; do
    $AWS ec2 release-address --allocation-id "$eip" || true
    ok "Released EIP $eip"
  done
else
  skip "No unassociated EIPs"
fi

# 10) Finally, delete the VPC
say "Deleting VPC $VPC_ID"
$AWS ec2 delete-vpc --vpc-id "$VPC_ID"
ok "VPC $VPC_ID deleted"

echo -e "\nAll done 🎉"
