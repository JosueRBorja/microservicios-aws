[CmdletBinding()]
param(
    [ValidateSet('Create','Verify')] [string] $Phase = 'Create',
    [string] $Region,
    [string] $Name = 'microservicios-lab',
    [string] $StatePath = (Join-Path ([System.IO.Path]::GetTempPath()) 'microservicios-demo.json')
)
$ErrorActionPreference = 'Stop'
$urls = @{}
if ($Region) {
    & "$PSScriptRoot/endpoints.ps1" -Region $Region -Name $Name | ForEach-Object { $urls[$_.Service] = $_.Url }
} else {
    $urls = @{'users-api'='http://localhost:8000'; 'auth-api'='http://localhost:8001'
        'orders-api'='http://localhost:8002'; 'products-api'='http://localhost:8003'}
}
function Call($Service, $Route, $Method = 'GET', $Body) {
    $request = @{Uri="$($urls[$Service])$Route"; Method=$Method; TimeoutSec=25}
    if ($null -ne $Body) {
        $request.ContentType='application/json'
        $request.Body=$Body | ConvertTo-Json -Compress
    }
    Invoke-RestMethod @request
}
function Assert($Condition, $Message) {
    if (!$Condition) { throw $Message }
}

$stamp = [guid]::NewGuid().ToString('N').Substring(0,12)
$cases = [ordered]@{
    'users-api' = @{route='/users'; create=@{name='Demo';email="$stamp@example.test";password='local-demo-only'}
        update=@{name='Demo actualizada'}; field='name'; expected='Demo actualizada'}
    'auth-api' = @{route='/credentials'; create=@{username="demo-$stamp";password='demo-inicial'}
        update=@{password='demo-actualizada'}; field='username'; expected="demo-$stamp"}
    'orders-api' = @{route='/orders'; create=@{item='Articulo demo';quantity=1}
        update=@{item='Articulo demo';quantity=2;status='pagado'}; field='status'; expected='pagado'}
    'products-api' = @{route='/products'; create=@{name='Producto demo';price=12.5;stock=1}
        update=@{stock=5}; field='stock'; expected=5}
}
$state = if ($Phase -eq 'Verify') { Get-Content -Raw $StatePath | ConvertFrom-Json -AsHashtable } else { @{} }
foreach ($service in $cases.Keys) {
    $case = $cases[$service]
    $health = Call $service '/health'
    Assert ($health.estado -eq 'activo') "Fallo de salud en $service"
    if ($Phase -eq 'Create') {
        $record = Call $service $case.route 'POST' $case.create
        $id = if ($service -eq 'auth-api') { $record.username } else { $record.id }
        Assert ($null -ne $id) "No se recibió identificador en $service"
        $route = "$($case.route)/$id"
        $updated = Call $service $route 'PUT' $case.update
        Assert ($updated.($case.field) -eq $case.expected) "Actualización inválida en $service"
        $state[$service] = @{id=$id; expected=$case.expected}
    }
    $entry = $state[$service]
    $route = "$($case.route)/$($entry.id)"
    $record = Call $service $route
    Assert ($record.($case.field) -eq $entry.expected) "Lectura inválida en $service"
    $key = if ($service -eq 'auth-api') { 'username' } else { 'id' }
    $listed = Call $service $case.route | Where-Object { $_.$key -eq $entry.id }
    Assert ($null -ne $listed) "El registro no aparece en la colección de $service"
    if ($service -eq 'auth-api') {
        $login = Call $service '/login' 'POST' @{username=$entry.id;password='demo-actualizada'}
        Assert ($login.valid -eq $true) "Falló el inicio de sesión"
    }
    if ($Phase -eq 'Verify') {
        $null = Call $service $route 'DELETE'
        try {
            $null = Call $service $route
            throw "El registro sigue disponible en $service"
        } catch {
            if ($_.Exception.Response.StatusCode -ne 404) { throw }
        }
    }
    Write-Host "$service $Phase OK ($($entry.id))"
}
if ($Phase -eq 'Create') { $state | ConvertTo-Json | Set-Content -Encoding utf8 $StatePath }
