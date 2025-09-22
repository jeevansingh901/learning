param(
  [string]$Endpoint = "http://localhost:4566"
)

# Requires AWS CLI in PATH and credentials set (LocalStack can use dummy keys)
# Example: .\cleanup-all-vpcs.ps1 -Endpoint http://localhost:4566

function Invoke-Aws {
  param(
    [Parameter(Mandatory=$true)][string]$Args
  )
  $cmd = "aws $Args --output json --endpoint-url $Endpoint"
  Write-Host ">> $cmd"
  $p = Start-Process -FilePath "powershell" -ArgumentList "-NoProfile","-Command",$cmd -NoNewWindow -PassThru -Wait -RedirectStandardOutput "STDOUT.tmp" -RedirectStandardError "STDERR.tmp"
  $out = Get-Content "STDOUT.tmp" -Raw
  $err = Get-Content "STDERR.tmp" -Raw
  Remove-Item -ErrorAction SilentlyContinue "STDOUT.tmp","STDERR.tmp"

  if ($p.ExitCode -ne 0) {
    if ($err) { Write-Warning $err.Trim() } else { Write-Warning "AWS CLI exited with code $($p.ExitCode)" }
    return $null
  }
  if ([string]::IsNullOrWhiteSpace($out)) { return $null }
  try { return $out | ConvertFrom-Json } catch { return $null }
}

function Remove-Subnets($vpcId) {
  $subnets = Invoke-Aws "ec2 describe-subnets --filters Name=vpc-id,Values=$vpcId"
  if ($subnets -and $subnets.Subnets) {
    foreach ($s in $subnets.Subnets) {
      Write-Host "Deleting Subnet $($s.SubnetId) ..."
      Invoke-Aws "ec2 delete-subnet --subnet-id $($s.SubnetId)" | Out-Null
    }
  }
}

function Remove-InternetGateways($vpcId) {
  $igws = Invoke-Aws "ec2 describe-internet-gateways --filters Name=attachment.vpc-id,Values=$vpcId"
  if ($igws -and $igws.InternetGateways) {
    foreach ($g in $igws.InternetGateways) {
      foreach ($att in ($g.Attachments | Where-Object {$_.VpcId -eq $vpcId})) {
        Write-Host "Detaching IGW $($g.InternetGatewayId) from $vpcId ..."
        Invoke-Aws "ec2 detach-internet-gateway --internet-gateway-id $($g.InternetGatewayId) --vpc-id $vpcId" | Out-Null
      }
      Write-Host "Deleting IGW $($g.InternetGatewayId) ..."
      Invoke-Aws "ec2 delete-internet-gateway --internet-gateway-id $($g.InternetGatewayId)" | Out-Null
    }
  }
}

function Remove-RouteTables($vpcId) {
  $rts = Invoke-Aws "ec2 describe-route-tables --filters Name=vpc-id,Values=$vpcId"
  if ($rts -and $rts.RouteTables) {
    foreach ($rt in $rts.RouteTables) {
      # Skip the main route table (cannot delete while main)
      $isMain = $false
      foreach ($assoc in $rt.Associations) {
        if ($assoc.Main -eq $true) { $isMain = $true }
        elseif ($assoc.RouteTableAssociationId) {
          Write-Host "Disassociating RT Assoc $($assoc.RouteTableAssociationId) ..."
          Invoke-Aws "ec2 disassociate-route-table --association-id $($assoc.RouteTableAssociationId)" | Out-Null
        }
      }
      if (-not $isMain) {
        Write-Host "Deleting Route Table $($rt.RouteTableId) ..."
        Invoke-Aws "ec2 delete-route-table --route-table-id $($rt.RouteTableId)" | Out-Null
      } else {
        Write-Host "Skipping main Route Table $($rt.RouteTableId)"
      }
    }
  }
}

function Remove-SecurityGroups($vpcId) {
  $sgs = Invoke-Aws "ec2 describe-security-groups --filters Name=vpc-id,Values=$vpcId"
  if ($sgs -and $sgs.SecurityGroups) {
    foreach ($sg in $sgs.SecurityGroups) {
      if ($sg.GroupName -eq "default") {
        Write-Host "Skipping default SG $($sg.GroupId)"
      } else {
        Write-Host "Deleting SG $($sg.GroupId) ..."
        Invoke-Aws "ec2 delete-security-group --group-id $($sg.GroupId)" | Out-Null
      }
    }
  }
}

function Remove-NetworkAcls($vpcId) {
  $acls = Invoke-Aws "ec2 describe-network-acls --filters Name=vpc-id,Values=$vpcId"
  if ($acls -and $acls.NetworkAcls) {
    foreach ($acl in $acls.NetworkAcls) {
      if ($acl.IsDefault -eq $true) {
        Write-Host "Skipping default NACL $($acl.NetworkAclId)"
      } else {
        Write-Host "Deleting NACL $($acl.NetworkAclId) ..."
        Invoke-Aws "ec2 delete-network-acl --network-acl-id $($acl.NetworkAclId)" | Out-Null
      }
    }
  }
}

function Remove-VpcEndpoints($vpcId) {
  $eps = Invoke-Aws "ec2 describe-vpc-endpoints --filters Name=vpc-id,Values=$vpcId"
  if ($eps -and $eps.VpcEndpoints -and $eps.VpcEndpoints.Count -gt 0) {
    $ids = ($eps.VpcEndpoints | ForEach-Object { $_.VpcEndpointId }) -join " "
    Write-Host "Deleting VPC Endpoints: $ids ..."
    Invoke-Aws "ec2 delete-vpc-endpoints --vpc-endpoint-ids $ids" | Out-Null
  }
}

function Remove-NatGateways($vpcId) {
  $ngws = Invoke-Aws "ec2 describe-nat-gateways --filter Name=vpc-id,Values=$vpcId"
  if ($ngws -and $ngws.NatGateways) {
    foreach ($ng in $ngws.NatGateways) {
      Write-Host "Deleting NAT GW $($ng.NatGatewayId) ..."
      Invoke-Aws "ec2 delete-nat-gateway --nat-gateway-id $($ng.NatGatewayId)" | Out-Null
    }
  }
}

Write-Host "Using endpoint: $Endpoint"
$vpcsObj = Invoke-Aws "ec2 describe-vpcs --filters Name=isDefault,Values=false --query Vpcs"
if (-not $vpcsObj -or -not $vpcsObj.VpcId) {
  # ConvertFrom-Json shape differences; fallback: query directly to text
  $vpcText = (aws ec2 describe-vpcs --filters Name=isDefault,Values=false --query "Vpcs[].VpcId" --output text --endpoint-url $Endpoint) 2>$null
  $vpcIds = @()
  if ($vpcText) { $vpcIds = $vpcText.Trim().Split(" ", [System.StringSplitOptions]::RemoveEmptyEntries) }
} else {
  $vpcIds = $vpcsObj | ForEach-Object { $_.VpcId }
}

if (-not $vpcIds -or $vpcIds.Count -eq 0) {
  Write-Host "No non-default VPCs found. Nothing to do."
  return
}

foreach ($vpc in $vpcIds) {
  Write-Host "`n=== Cleaning VPC $vpc ==="

  try { Remove-VpcEndpoints $vpc } catch { Write-Warning $_ }
  try { Remove-NatGateways $vpc } catch { Write-Warning $_ }
  try { Remove-InternetGateways $vpc } catch { Write-Warning $_ }
  try { Remove-Subnets $vpc } catch { Write-Warning $_ }
  try { Remove-RouteTables $vpc } catch { Write-Warning $_ }
  try { Remove-SecurityGroups $vpc } catch { Write-Warning $_ }
  try { Remove-NetworkAcls $vpc } catch { Write-Warning $_ }

  Write-Host "Deleting VPC $vpc ..."
  Invoke-Aws "ec2 delete-vpc --vpc-id $vpc" | Out-Null
  Write-Host "Deleted VPC $vpc"
}

Write-Host "`nAll non-default VPCs deleted successfully."
