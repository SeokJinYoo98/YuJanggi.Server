# Windows PowerShell 5.1 / PowerShell 7. Run in a separate process.
param([ValidateSet('Start','Stop','Seed','CopyPassword')][string]$Action = 'Start')
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'YuJanggi\MonitoringDev'
$data = Join-Path $root 'postgres18'
$bin = 'C:\Program Files\PostgreSQL\18\bin'
$port = 55487
$db = 'yj_monitor_dev'
$web = Join-Path $PSScriptRoot 'Dashboard\bin\Release\net10.0\Dashboard.exe'
$collector = Join-Path $PSScriptRoot 'Collector\bin\Release\net10.0\Collector.exe'
$url = 'http://127.0.0.1:5187/'
$pidFile = Join-Path $root 'dashboard.pid'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Read-DevSecret($name) {
    $secret = Import-Clixml -LiteralPath "$root\$name.xml"
    return [Net.NetworkCredential]::new('', $secret).Password
}
function Invoke-DevSql([string]$statement, $database = $db) {
    $env:PGPASSWORD = Read-DevSecret 'owner'
    try {
        $answer = $statement | & "$bin\psql.exe" -w -X -qAt -v ON_ERROR_STOP=1 -h 127.0.0.1 -p $port -d $database -U yj_dev_owner 2>$null
        if ($LASTEXITCODE) { throw 'Local development database check failed.' }
        return $answer
    } finally { $env:PGPASSWORD = $null }
}
function Test-DevPort($number) {
    return $number -in [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port
}
function Test-DevPostgres {
    if (!(Test-Path "$data\PG_VERSION")) { return $false }
    & "$bin\pg_ctl.exe" -D $data status >$null
    return $LASTEXITCODE -eq 0
}
function Get-DevWeb {
    if (Test-Path $pidFile) {
        $id, $ticks = Get-Content $pidFile
        $proc = Get-Process -Id $id -ErrorAction SilentlyContinue
        if ($proc -and $proc.Path -eq $web -and $proc.StartTime.Ticks -eq [long]$ticks) { return $proc }
    }
}

if ($Action -eq 'CopyPassword') {
    Set-Clipboard -Value (Read-DevSecret 'web')
    Write-Output 'Password copied for monitor. Clear your clipboard after pasting.'
    return
}
if ($Action -eq 'Stop') {
    $proc = Get-DevWeb
    if ($proc) { $proc.Kill(); $proc.WaitForExit() }
    if (Test-DevPostgres) {
        & "$bin\pg_ctl.exe" -D $data -m fast -w stop
        if ($LASTEXITCODE) { throw 'Stop failed.' }
    }
    return
}
if (!(Test-Path $web) -or !(Test-Path $collector)) { throw 'Run dotnet build Monitoring.slnx -c Release first.' }
if ((Test-DevPort 5187) -and !(Get-DevWeb)) { throw 'Port 5187 is occupied.' }
if ((Test-DevPort $port) -and !(Test-DevPostgres)) { throw 'Development DB port is occupied.' }

# Do not inherit external database settings in development processes.
Get-ChildItem Env: | Where-Object Name -Match '^(PG|YJ_)' | ForEach-Object {
    [Environment]::SetEnvironmentVariable($_.Name, $null, 'Process')
}
$new = !(Test-Path $root)
if ($new) {
    $null = New-Item -ItemType Directory -Path $root
    $acl = Get-Acl $root
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
        [Security.Principal.WindowsIdentity]::GetCurrent().User, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $root -AclObject $acl
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    foreach ($name in 'owner','writer','reader','web') {
        $bytes = New-Object byte[] 24
        $rng.GetBytes($bytes)
        $password = [BitConverter]::ToString($bytes).Replace('-','')
        ConvertTo-SecureString $password -AsPlainText -Force | Export-Clixml "$root\$name.xml"
    }
    $rng.Dispose()
    try {
        [IO.File]::WriteAllText("$root\bootstrap", (Read-DevSecret 'owner'), $utf8)
        & "$bin\initdb.exe" -D $data -U yj_dev_owner -A scram-sha-256 --pwfile="$root\bootstrap" --locale=C -E UTF8 >$null
        if ($LASTEXITCODE) { throw 'initdb failed.' }
    } finally { Remove-Item -LiteralPath "$root\bootstrap" }
} elseif (!(Test-Path "$root\ready") -or !(Test-Path "$data\PG_VERSION")) {
    throw 'Unrecognized or incomplete development directory. Nothing was reset.'
}
if (!(Test-DevPostgres)) {
    & "$bin\pg_ctl.exe" -D $data -o "-h 127.0.0.1 -p $port" -l "$root\postgres.log" -w start
    if ($LASTEXITCODE) { throw 'Development postgres startup failed.' }
}
if ($new) {
    Invoke-DevSql "CREATE DATABASE $db" postgres
    $schema = (Get-Content "$PSScriptRoot\schema.sql" -Encoding UTF8 | Where-Object { $_ -notmatch '^--' }) -join [Environment]::NewLine
    Invoke-DevSql $schema
    Invoke-DevSql "ALTER ROLE yj_collector PASSWORD '$(Read-DevSecret 'writer')'; ALTER ROLE yj_dashboard PASSWORD '$(Read-DevSecret 'reader')';"
    Set-Content "$root\ready" 'yj_monitor_dev'
}
$check = Invoke-DevSql "SELECT EXISTS(SELECT FROM monitor.errors WHERE origin='receive') IS NOT NULL AND has_table_privilege('yj_collector','monitor.errors','INSERT') AND has_table_privilege('yj_dashboard','monitor.errors','SELECT') AND NOT has_table_privilege('yj_dashboard','monitor.errors','INSERT,UPDATE,DELETE,TRUNCATE')"
if ($check -ne 't') { throw 'Unexpected development schema or permissions.' }
$conn = "Host=127.0.0.1;Port=$port;Database=$db;SSL Mode=Disable"
if ($new -or $Action -eq 'Seed') {
    $env:YJ_WRITE_DB = "$conn;Username=yj_collector;Password=$(Read-DevSecret 'writer')"
    try { & "$PSScriptRoot\SeedLocal.ps1" -Collector $collector }
    finally { $env:YJ_WRITE_DB = $null }
    Invoke-DevSql "SELECT d.day,coalesce(sum(hits) FILTER (WHERE origin='receive'),0),coalesce(sum(hits) FILTER (WHERE origin='send'),0),coalesce(sum(hits) FILTER (WHERE origin='unknown'),0) FROM monitor.days d LEFT JOIN monitor.errors USING(day) GROUP BY d.day ORDER BY d.day DESC LIMIT 7"
}
if (!(Get-DevWeb)) {
    $env:YJ_READ_DB = "$conn;Username=yj_dashboard;Password=$(Read-DevSecret 'reader')"
    $env:YJ_WEB_PASSWORD = Read-DevSecret 'web'
    try {
        $proc = Start-Process -FilePath $web -WorkingDirectory (Split-Path $web) -WindowStyle Hidden -PassThru
        @($proc.Id, $proc.StartTime.Ticks) | Set-Content $pidFile
        for ($i=0; $i -lt 60 -and !(Test-DevPort 5187); $i++) { Start-Sleep -Milliseconds 250 }
        if ($proc.HasExited -or !(Test-DevPort 5187)) { throw 'Dashboard startup failed.' }
    } finally {
        $env:YJ_READ_DB = $null
        $env:YJ_WEB_PASSWORD = $null
    }
}
Write-Output $url
