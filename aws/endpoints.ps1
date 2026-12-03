[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Region, [string] $Name = 'microservicios-lab')
$ErrorActionPreference = 'Stop'
function Invoke-Aws {
    & aws @args --region $Region --no-cli-pager
    if ($LASTEXITCODE) { throw "AWS CLI falló ($($args[0]) $($args[1]))" }
}
$cluster = Invoke-Aws cloudformation describe-stacks --stack-name "$Name-app" --query "Stacks[0].Outputs[?OutputKey=='Cluster'].OutputValue | [0]" --output text
$services = [ordered]@{'users-api'=8000; 'auth-api'=8001; 'orders-api'=8002; 'products-api'=8003}
foreach ($service in $services.Keys) {
    $task = Invoke-Aws ecs list-tasks --cluster $cluster --service-name $service --desired-status RUNNING --query 'taskArns[0]' --output text
    if ($task -eq 'None') { throw "Sin tarea activa para $service." }
    $eni = Invoke-Aws ecs describe-tasks --cluster $cluster --tasks $task --query "tasks[0].attachments[].details[?name=='networkInterfaceId'].value | [0][0]" --output text
    $ip = Invoke-Aws ec2 describe-network-interfaces --network-interface-ids $eni --query 'NetworkInterfaces[0].Association.PublicIp' --output text
    if ($ip -eq 'None') { throw "Sin IP pública para $service." }
    [pscustomobject]@{Service=$service; Url="http://${ip}:$($services[$service])"; Task=$task}
}
