# PowerShell 7, Windows. Run after dotnet build Monitoring.slnx (Debug).
param([string]$Bin = 'C:\Program Files\PostgreSQL\18\bin')
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ('yj-check-' + [guid]::NewGuid())
$data = Join-Path $root 'pg'
$port = Get-Random -Minimum 49152 -Maximum 62000
$web = $null
$started = $false
function New-CheckPassword { [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)) }
function Assert-Check($condition, $name) {
    if (!$condition) { throw "FAIL $name" }
    Write-Output "PASS $name"
}
function Invoke-CheckSql($query) {
    $result = $query | & "$Bin\psql.exe" -X -qAt -v ON_ERROR_STOP=1 2>$null
    if ($LASTEXITCODE) { throw 'SQL failed' }
    return $result
}
function Invoke-CollectorCheck($date, $path, $expected) {
    & dotnet "$PSScriptRoot\Collector\bin\Debug\net10.0\Collector.dll" $date --file $path
    Assert-Check ($LASTEXITCODE -eq $expected) "collector exit $expected"
}

# Keep the caller's environment unchanged.
$names = 'PGPASSWORD','PGHOST','PGPORT','PGUSER','PGDATABASE','YJ_WEB_PASSWORD','YJ_READ_DB','YJ_WRITE_DB'
$saved = @{}
foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    $null = New-Item -ItemType Directory -Path $root
    $env:PGHOST = '127.0.0.1'
    $env:PGPORT = "$port"
    $env:PGUSER = 'checkowner'
    $env:PGDATABASE = 'postgres'
    $env:PGPASSWORD = New-CheckPassword
    Set-Content "$root\initial" $env:PGPASSWORD -Encoding ascii
    & "$Bin\initdb.exe" -D $data -U checkowner -A scram-sha-256 --pwfile="$root\initial" --locale=C -E UTF8 >$null
    if ($LASTEXITCODE) { throw 'initdb failed' }
    Remove-Item -LiteralPath "$root\initial"
    & "$Bin\pg_ctl.exe" -D $data -o "-h 127.0.0.1 -p $port" -l "$root\pg.log" -w start
    if ($LASTEXITCODE) { throw 'pg_ctl failed' }
    $started = $true
    Invoke-CheckSql (Get-Content -Raw "$PSScriptRoot\schema.sql")
    $writer = New-CheckPassword
    $reader = New-CheckPassword
    Invoke-CheckSql "ALTER ROLE yj_collector PASSWORD '$writer'; ALTER ROLE yj_dashboard PASSWORD '$reader';"
    $conn = "Host=127.0.0.1;Port=$port;Database=postgres;SSL Mode=Disable"
    $env:YJ_WRITE_DB = "$conn;Username=yj_collector;Password=$writer"
    $day = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(9)).Date.AddDays(-1)
    $date = $day.ToString('yyyy-MM-dd')
    $zero = $day.AddDays(-1).ToString('yyyy-MM-dd')
    $start = [DateTimeOffset]::Parse($date + 'T00:00:00+09:00').ToUnixTimeSeconds() * 1000000
    $sample = Get-Content "$PSScriptRoot\sample.jsonl" | ForEach-Object { $_ | ConvertFrom-Json }
    $base = [long]$sample[0].__REALTIME_TIMESTAMP
    foreach ($entry in $sample) {
        $entry.__REALTIME_TIMESTAMP = [string]($start + ([long]$entry.__REALTIME_TIMESTAMP - $base))
        $entry | ConvertTo-Json -Compress | Add-Content "$root\input"
    }
    $sample[-1].__REALTIME_TIMESTAMP = [string]($start - 1)
    $sample[-1] | ConvertTo-Json -Compress | Set-Content "$root\zero"
    Invoke-CollectorCheck $zero "$root\zero" 0
    $extra = $sample[0]
    foreach ($value in -1,-2,-3,-4,-5,-6) {
        $extra.MESSAGE = "[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: $value" + [char]10 + $sample[1].MESSAGE
        $extra | ConvertTo-Json -Compress | Add-Content "$root\extra"
    }
    Invoke-CollectorCheck $date "$root\extra" 0
    Invoke-CollectorCheck $date "$root\input" 0
    Invoke-CollectorCheck $date "$root\input" 0
    $sql = "SELECT value,hits,extract(epoch from first_at)::bigint,extract(epoch from last_at)::bigint FROM monitor.errors WHERE day='$date' ORDER BY value DESC"
    $snapshot = (Invoke-CheckSql $sql) -join ','
    $s = $start / 1000000
    Assert-Check ($snapshot -eq "1195725856|2|$s|$($s+86399),1094861636|1|$($s+2)|$($s+2)") 'KST boundaries, times, stack, idempotency'
    Invoke-CollectorCheck $date "$root\missing" 1
    Set-Content "$root\empty" ''
    Invoke-CollectorCheck $date "$root\empty" 3
    Copy-Item "$root\input" "$root\broken"
    Add-Content "$root\broken" '{'
    Invoke-CollectorCheck $date "$root\broken" 1
    Assert-Check (((Invoke-CheckSql $sql) -join ',') -eq $snapshot) 'preserved after missing, empty and broken input'
    Assert-Check ((Invoke-CheckSql "SELECT bool_and(has_table_privilege('yj_dashboard',oid,'SELECT') AND NOT has_table_privilege('yj_dashboard',oid,'INSERT,UPDATE,DELETE,TRUNCATE')) FROM pg_class WHERE relnamespace='monitor'::regnamespace AND relkind='r'") -eq 't') 'read-only role'
    # 같은 값의 세 예외를 발생 시각과 스택으로 구별한다. 마지막 예외는 스택 없이 EOF.
    $errorLine = '[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: 1195725856'
    $messages = @(
        $errorLine
        '[Error]:    at YuJanggi.Protocol.Framing.MessageFramer.DecodeBodyLength(...)'
        '[Error]:    at YuJanggi.Server.Transport.Tcp.TcpClientConnection.ReceiveAsync(...)'
        $errorLine
        '[Error]:    at YuJanggi.Protocol.Framing.MessageFramer.Encode(...)'
        $errorLine
    )
    for ($i=0; $i -lt $messages.Count; $i++) {
        @{__REALTIME_TIMESTAMP=[string]($start + $i * 1000000); MESSAGE=$messages[$i]} |
            ConvertTo-Json -Compress | Add-Content "$root\origins"
    }
    Invoke-CollectorCheck $date "$root\origins" 0
    $origins = (Invoke-CheckSql "SELECT origin,value,hits,extract(epoch from first_at)::bigint FROM monitor.errors WHERE day='$date' ORDER BY first_at") -join ','
    Assert-Check ($origins -eq "receive|1195725856|1|$s,send|1195725856|1|$($s+3),unknown|1195725856|1|$($s+5)") 'one receive, one send, one unknown for identical values'
    $env:YJ_WRITE_DB = $null
    $env:PGPASSWORD = $null
    $env:YJ_WEB_PASSWORD = New-CheckPassword
    $env:YJ_READ_DB = "$conn;Username=yj_dashboard;Password=$reader"
    $web = Start-Process dotnet -ArgumentList @('Dashboard.dll') -WorkingDirectory "$PSScriptRoot\Dashboard\bin\Debug\net10.0" -WindowStyle Hidden -PassThru
    $url = 'http://127.0.0.1:5187/'
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if ($web.HasExited) { throw 'Dashboard startup failed' }
        try { $reply = Invoke-WebRequest $url -NoProxy -SkipHttpErrorCheck; break } catch {}
    }
    Assert-Check ($reply.StatusCode -eq 401) 'anonymous blocked'
    $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("monitor:$env:YJ_WEB_PASSWORD"))
    $page = Invoke-WebRequest $url -NoProxy -Headers @{Authorization="Basic $token"} -SkipHttpErrorCheck
    Assert-Check ($page.StatusCode -eq 200) 'authenticated'
    $html = [Net.WebUtility]::HtmlDecode($page.Content)
    Assert-Check ($html.Contains('수신 오류 1건') -and $html.Contains('송신 오류 1건') -and
        $html.Contains('출처 미확인 1건') -and $html.Contains('<b>1</b>') -and
        ([regex]::Matches($html, '<tr class="result">')).Count -eq 1 -and
        $html -match '1195725856</summary></details></td>\s*<td>1회</td>\s*<td>HTTP GET 요청 시작과 일치</td>') 'only DecodeBodyLength in chart and top 5'
    Assert-Check ($html.Contains('<tr><th>수신 값</th><th>횟수</th><th>해석</th></tr>') -and
        $html -match '(?s)어떻게 알아냈나.*수신 판정 근거.*MessageFramer.DecodeBodyLength.*변환 방식.*4바이트.*빅엔디언.*해석 근거.*1195725856 → 47 45 54 20 → GET␠.*판단 범위.*HTTP GET.*전체 HTTP 요청인지.*주소.*공격 의도' -and
        !$html.Contains('TcpClientConnection.ReceiveAsync') -and !$html.Contains('[Error]:')) 'three columns, ordered GET evidence and limits, no raw frames'
    $env:YJ_WRITE_DB = "$conn;Username=yj_collector;Password=$writer"
    Invoke-CollectorCheck $date "$root\input" 0
    $page = Invoke-WebRequest $url -NoProxy -Headers @{Authorization="Basic $token"}
    $html = [Net.WebUtility]::HtmlDecode($page.Content)
    Assert-Check ($html.Contains('<b>3</b>') -and $html.Contains('<b>0</b>') -and ([regex]::Matches($html, 'class="missing"')).Count -eq 5) '3 errors, zero and 5 missing days'
    Assert-Check ($html -match '(?s)1195725856</summary></details></td>\s*<td>2회</td>.*1094861636</summary></details></td>\s*<td>1회</td>.*문자열 ABCD, 용도 미확인.*41 42 43 44 → ABCD') 'descending counts and printable unclassified data'
    Assert-Check (!$html.Contains($writer) -and !$html.Contains($reader)) 'no DB passwords in HTML'
    foreach ($value in 1195725856,1751477360) {
        $line = "[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: $value"
        @{__REALTIME_TIMESTAMP=[string]($start - 1); MESSAGE=$line + [char]10 + $sample[1].MESSAGE} |
            ConvertTo-Json -Compress | Add-Content "$root\prior"
    }
    Invoke-CollectorCheck $zero "$root\prior" 0
    $page = Invoke-WebRequest $url -NoProxy -Headers @{Authorization="Basic $token"}
    $html = [Net.WebUtility]::HtmlDecode($page.Content)
    Assert-Check (([regex]::Matches($html, '1195725856</summary>')).Count -eq 1 -and
        $html -match '1195725856</summary></details></td>\s*<td>3회</td>' -and
        $html -cmatch '(?s)문자열 help, 용도 미확인.*1751477360 → 68 65 6C 70 → help.*ASCII 문자열 help.*용도나 사용된 프로토콜') 'cross-day grouping and help without command attribution'
    Invoke-CollectorCheck $zero "$root\zero" 0
    Invoke-CollectorCheck $date "$root\extra" 0
    $page = Invoke-WebRequest $url -NoProxy -Headers @{Authorization="Basic $token"}
    $html = [Net.WebUtility]::HtmlDecode($page.Content)
    Assert-Check ($html.Contains('<b>6</b>') -and !$html.Contains('1195725856') -and
        ([regex]::Matches($html, '<tr class="result">')).Count -eq 5 -and
        $html.Contains('<td>미분류</td>') -and $html.Contains('FF FF FF FA → ····') -and
        !$html.Contains('>-1</summary>')) 'replacement, nonprintable signed bytes, deterministic top 5'
}
finally {
    if ($web -and !$web.HasExited) { $web.Kill(); $web.WaitForExit() }
    if ($started) { & "$Bin\pg_ctl.exe" -D $data -m fast -w stop }
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    if ((Test-Path -LiteralPath $root) -and (Split-Path $root -Leaf) -match '^yj-check-[0-9a-f-]{36}$' -and
        (Resolve-Path $root).Path -eq [IO.Path]::GetFullPath($root) -and !(Test-Path "$data\postmaster.pid")) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
