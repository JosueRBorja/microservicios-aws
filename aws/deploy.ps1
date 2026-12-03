[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Region,
    [Parameter(Mandatory)] [string] $VpcId,
    [Parameter(Mandatory)] [string[]] $Subnets,
    [Parameter(Mandatory)] [string] $ClientCidr,
    [ValidatePattern('^[a-z][a-z0-9-]{0,30}$')] [string] $Name = 'microservicios-lab',
    [ValidatePattern('^[a-zA-Z0-9_.-]+$')] [string] $Tag = (Get-Date -Format 'yyyyMMddHHmmss')
)
$ErrorActionPreference = 'Stop'
function Invoke-Aws {
    & aws @args --region $Region --no-cli-pager
    if ($LASTEXITCODE) { throw "AWS CLI falló ($($args[0]) $($args[1]))" }
}
function Invoke-Docker {
    & docker.exe @args
    if ($LASTEXITCODE) { throw "Docker falló ($($args[0]))" }
}
function Outputs($Stack) {
    $rows = Invoke-Aws cloudformation describe-stacks --stack-name $Stack --query 'Stacks[0].Outputs' --output json | ConvertFrom-Json
    $result = @{}
    foreach ($row in $rows) { $result[$row.OutputKey] = $row.OutputValue }
    return $result
}
if ($Subnets.Count -lt 2) { throw 'Indica dos subredes públicas de zonas distintas.' }
$root = Split-Path $PSScriptRoot -Parent
$registryStack = "$Name-ecr"
$serviceStack = "$Name-app"
$services = 'Users', 'Auth', 'Orders', 'Products'

Invoke-Docker info --format '{{.ServerVersion}}'
$null = Invoke-Aws sts get-caller-identity
Invoke-Aws cloudformation deploy --template-file "$PSScriptRoot/ecr.json" --stack-name $registryStack --no-fail-on-empty-changeset
$repositories = Outputs $registryStack
$registry = $repositories.UsersRepository.Split('/')[0]
Invoke-Aws ecr get-login-password | docker.exe login --username AWS --password-stdin $registry
if ($LASTEXITCODE) { throw 'Falló la autenticación de Docker en ECR.' }

$parameters = @("VpcId=$VpcId", "Subnets=$($Subnets -join ',')", "ClientCidr=$ClientCidr")
foreach ($service in $services) {
    $repository = $repositories["${service}Repository"]
    $image = "${repository}:${Tag}"
    $folder = $service.ToLowerInvariant() + '-api'
    Invoke-Docker build --platform linux/amd64 --tag $image (Join-Path $root $folder)
    Invoke-Docker push $image
    Invoke-Aws ecr describe-images --repository-name ($repository -replace '^[^/]+/', '') --image-ids "imageTag=$Tag" --query 'imageDetails[].imageDigest'
    $parameters += "${service}Image=$image"
}

Invoke-Aws cloudformation deploy --template-file "$PSScriptRoot/ecs-rds.json" --stack-name $serviceStack --capabilities CAPABILITY_IAM --parameter-overrides @parameters DesiredCount=0 --no-fail-on-empty-changeset
$config = Outputs $serviceStack
$network = "awsvpcConfiguration={subnets=[$($Subnets -join ',')],securityGroups=[$($config.SecurityGroup)],assignPublicIp=ENABLED}"
$bootstrap = Invoke-Aws ecs run-task --cluster $config.Cluster --task-definition $config.Bootstrap --launch-type FARGATE --network-configuration $network --output json | ConvertFrom-Json
if ($bootstrap.failures.Count -or !$bootstrap.tasks) { throw "No se pudo iniciar la tarea de preparación de RDS." }
$task = $bootstrap.tasks[0].taskArn
Invoke-Aws ecs wait tasks-stopped --cluster $config.Cluster --tasks $task
$result = Invoke-Aws ecs describe-tasks --cluster $config.Cluster --tasks $task --output json | ConvertFrom-Json
if ($result.tasks[0].containers[0].exitCode -ne 0) {
    Invoke-Aws logs tail $config.BootstrapLogGroup --since 30m
    throw "Falló la preparación de RDS. $($result.tasks[0].stoppedReason)"
}
Invoke-Aws cloudformation deploy --template-file "$PSScriptRoot/ecs-rds.json" --stack-name $serviceStack --capabilities CAPABILITY_IAM --parameter-overrides @parameters DesiredCount=1 --no-fail-on-empty-changeset
Write-Host "Clúster ECS: $($config.Cluster)"
Write-Host "Instancia RDS: $($config.Database)"
