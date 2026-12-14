param([Parameter(Mandatory)][string]$Collector)
$ErrorActionPreference = 'Stop'
if ($env:YJ_WRITE_DB -notlike 'Host=127.0.0.1;Port=55487;Database=yj_monitor_dev;SSL Mode=Disable;Username=yj_collector;Password=*') {
    throw 'Use LocalDev.ps1 Seed with the isolated sample DB.'
}
$sample = Get-Content "$PSScriptRoot\sample.jsonl" -Encoding UTF8 | ForEach-Object { $_ | ConvertFrom-Json }
$received = $sample[1].MESSAGE
$sent = $received.Replace('DecodeBodyLength','Encode')
$values = 1195725856,1347769376,1751477360,1094861636,-1
# Stable per weekday. Wednesday stays missing, Friday is collected with zero receives.
$today = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(9)).Date
$file = [IO.Path]::GetTempFileName()
$utf8 = New-Object System.Text.UTF8Encoding($false)
try {
    foreach ($offset in 7..1) {
        $day = $today.AddDays(-$offset)
        $weekday = [int]$day.DayOfWeek
        $count = @(9,4,12,0,7,0,15)[$weekday]
        $time = [DateTimeOffset]::new($day,[TimeSpan]::FromHours(9)).ToUnixTimeSeconds()
        $lines = New-Object 'System.Collections.Generic.List[string]'
        if ($weekday -ne 3) {
            $lines.Add($sample[-1].MESSAGE)
            for ($i=0; $i -lt $count; $i++) {
                $index = @(0,1,0,2,0,3,1,0,4,2,0,1,3,0,1)[$i]
                $lines.Add($sample[0].MESSAGE.Replace('1195725856',[string]$values[$index]))
                $lines.Add($received)
            }
            if ($weekday -in 1,2,4) {
                $lines.Add($sample[0].MESSAGE)
                $lines.Add($sent)
            }
            if ($weekday -in 0,6) { $lines.Add($sample[0].MESSAGE) }
        }
        $records = foreach ($message in $lines) {
            $time++
            @{__REALTIME_TIMESTAMP=[string]($time * 1000000); MESSAGE=$message} | ConvertTo-Json -Compress
        }
        [IO.File]::WriteAllText($file, ($records -join [Environment]::NewLine), $utf8)
        & $Collector $day.ToString('yyyy-MM-dd') --file $file
        $expected = if ($weekday -eq 3) { 3 } else { 0 }
        if ($LASTEXITCODE -ne $expected) { throw 'Sample aggregation failed.' }
    }
} finally { Remove-Item -LiteralPath $file }
