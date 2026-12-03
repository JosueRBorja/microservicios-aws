[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Region, [string] $Name = 'microservicios-lab')
$ErrorActionPreference = 'Stop'
function Invoke-Aws {
    & aws @args --region $Region --no-cli-pager
    if ($LASTEXITCODE) { throw "AWS CLI falló ($($args[0]) $($args[1]))" }
}
$stack = (Invoke-Aws cloudformation describe-stacks --stack-name "$Name-app" --output json | ConvertFrom-Json).Stacks[0]
$values = @{}
foreach ($item in $stack.Outputs) { $values[$item.OutputKey] = $item.OutputValue }
$subnets = ($stack.Parameters | Where-Object ParameterKey -eq Subnets).ParameterValue
$network = "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$($values.SecurityGroup)],assignPublicIp=ENABLED}"
$query = @'
set -eu
psql -v ON_ERROR_STOP=1 postgres <<'SQL'
SELECT r.name AS rol, d.name AS base, has_database_privilege(r.name, d.name, 'CONNECT') AS acceso
FROM (VALUES ('users_app'), ('auth_app'), ('orders_app'), ('products_app')) AS r(name)
CROSS JOIN (VALUES ('users_db'), ('auth_db'), ('orders_db'), ('products_db')) AS d(name)
ORDER BY rol, base;
SQL
PGUSER=users_app PGPASSWORD="$USERS_PASSWORD" psql -v ON_ERROR_STOP=1 users_db -c 'SELECT id, name FROM users ORDER BY id DESC LIMIT 5'
PGUSER=auth_app PGPASSWORD="$AUTH_PASSWORD" psql -v ON_ERROR_STOP=1 auth_db -c 'SELECT username FROM credentials LIMIT 5' -c 'SELECT id, username, valid FROM login_attempts ORDER BY id DESC LIMIT 5'
PGUSER=orders_app PGPASSWORD="$ORDERS_PASSWORD" psql -v ON_ERROR_STOP=1 orders_db -c 'SELECT id, status FROM orders ORDER BY id DESC LIMIT 5'
PGUSER=products_app PGPASSWORD="$PRODUCTS_PASSWORD" psql -v ON_ERROR_STOP=1 products_db -c 'SELECT id, stock FROM products ORDER BY id DESC LIMIT 5'
'@
$overrides = @{containerOverrides=@(@{name='bootstrap'; command=@($query.Replace([string][char]13, ""))})} | ConvertTo-Json -Compress -Depth 5
$file = New-TemporaryFile
try {
    $overrides | Set-Content -Encoding utf8NoBOM $file.FullName
    $run = Invoke-Aws ecs run-task --cluster $values.Cluster --task-definition $values.Bootstrap --launch-type FARGATE --network-configuration $network --overrides "file://$($file.FullName)" --output json | ConvertFrom-Json
    if ($run.failures.Count -or !$run.tasks) { throw 'La tarea de consulta no se inició.' }
    $task = $run.tasks[0].taskArn
    Invoke-Aws ecs wait tasks-stopped --cluster $values.Cluster --tasks $task
    $result = (Invoke-Aws ecs describe-tasks --cluster $values.Cluster --tasks $task --output json | ConvertFrom-Json).tasks[0]
    $taskId = ($task -split '/')[-1]
    Invoke-Aws logs tail $values.BootstrapLogGroup --since 30m --format short --log-stream-names "ecs/bootstrap/$taskId"
    if ($result.containers[0].exitCode -ne 0) { throw "Falló la consulta: $($result.stoppedReason)" }
} finally {
    Remove-Item -LiteralPath $file.FullName
}
