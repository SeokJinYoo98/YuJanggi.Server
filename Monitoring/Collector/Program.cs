using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using Monitoring;
using Npgsql;

if (args is not [_, "--journal"] and not [_, "--file", _])
{
    Console.Error.WriteLine("Collector yyyy-MM-dd|yesterday --journal | --file <journal.jsonl>");
    return 2;
}

var day = Kst.Today.AddDays(-1);
if (args[0] != "yesterday" &&
    !DateOnly.TryParseExact(args[0], "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out day))
    return 2;

var totals = new Dictionary<(int Value, string Origin), Bucket>();
bool seen = false;
try
{
    if (args.Length == 3)
    {
        using var file = new StreamReader(args[2], new UTF8Encoding(false, true));
        await Read(file);
    }
    else
    {
        var start = Kst.Start(day);
        var command = new ProcessStartInfo("journalctl")
        {
            UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false, true),
            ArgumentList = { "--system", "--no-pager", "--all", "-u", "yujanggi.service",
                "-o", "json", "--output-fields=MESSAGE",
                $"--since=@{start.ToUnixTimeSeconds()}", $"--until=@{start.AddDays(1).ToUnixTimeSeconds()}" }
        };
        using var process = Process.Start(command)!;
        var warnings = process.StandardError.ReadToEndAsync();
        try
        {
            await Read(process.StandardOutput);
            await process.WaitForExitAsync();
            if (process.ExitCode != 0 || !string.IsNullOrWhiteSpace(await warnings))
                throw new IOException();
        }
        finally
        {
            if (!process.HasExited) process.Kill();
        }
    }
}
catch
{
    Console.Error.WriteLine("로그 조회 또는 형식 오류. 저장하지 않았습니다.");
    return 1;
}

if (!seen)
{
    Console.WriteLine($"{day:yyyy-MM-dd} 로그 없음. 기존 집계 유지.");
    return 3;
}

try
{
    await using var db = Database.Open(writer: true);
    await using var connection = await db.OpenConnectionAsync();
    await using var transaction = await connection.BeginTransactionAsync();
    await Execute("SELECT pg_advisory_xact_lock(59271, $1)", day.DayNumber);
    await Execute("DELETE FROM monitor.days WHERE day = $1", day);
    await Execute("INSERT INTO monitor.days VALUES ($1)", day);
    foreach (var ((value, origin), bucket) in totals)
    {
        var meaning = origin switch
        {
            "receive" => Header.Decode(value).Meaning,
            "send" => "송신 오류",
            _ => "출처 미확인"
        };
        await Execute("""
            INSERT INTO monitor.errors(day, value, origin, meaning, hits, first_at, last_at)
            VALUES ($1, $2, $3, $4, $5, $6, $7)
            """, day, value, origin, meaning, bucket.Count, bucket.First, bucket.Last);
    }
    await transaction.CommitAsync();

    async Task Execute(string sql, params object[] values)
    {
        await using var cmd = new NpgsqlCommand(sql, connection, transaction);
        foreach (var value in values) cmd.Parameters.Add(new NpgsqlParameter { Value = value });
        await cmd.ExecuteNonQueryAsync();
    }
}
catch
{
    Console.Error.WriteLine("집계 DB 설정 또는 저장 오류.");
    return 4;
}
long Count(string origin) => totals.Where(t => t.Key.Origin == origin).Sum(t => t.Value.Count);
Console.WriteLine($"{day:yyyy-MM-dd} 수신 오류 {Count("receive")}건, 송신 오류 {Count("send")}건, 출처 미확인 {Count("unknown")}건");
return 0;

async Task Read(TextReader reader)
{
    const string prefix = "[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: ";
    const string framer = "at YuJanggi.Protocol.Framing.MessageFramer.";
    (int Value, DateTime Time)? pending = null;
    var decode = false;
    var encode = false;
    var start = Kst.Start(day).UtcDateTime;
    var end = start.AddDays(1);

    void Finish()
    {
        if (pending is not { } error) return;
        var origin = decode == encode ? "unknown" : decode ? "receive" : "send";
        var key = (error.Value, origin);
        if (!totals.TryGetValue(key, out var bucket))
            totals[key] = bucket = new Bucket(error.Time);
        bucket.Count++;
        if (error.Time < bucket.First) bucket.First = error.Time;
        if (error.Time > bucket.Last) bucket.Last = error.Time;
        pending = null;
        decode = encode = false;
    }

    while (await reader.ReadLineAsync() is { } line)
    {
        if (string.IsNullOrWhiteSpace(line)) continue;
        using var entry = JsonDocument.Parse(line);
        var root = entry.RootElement;
        var micros = long.Parse(root.GetProperty("__REALTIME_TIMESTAMP").GetString()!, CultureInfo.InvariantCulture);
        var utc = DateTime.UnixEpoch.AddTicks(checked(micros * 10));
        if (utc < start || utc >= end)
        {
            Finish();
            continue;
        }
        var message = root.GetProperty("MESSAGE").GetString() ?? throw new InvalidDataException();
        seen = true;
        // journalctl은 한 예외의 각 프레임을 별도 MESSAGE로 기록할 수 있다.
        foreach (var part in message.Split('\n'))
        {
            var frame = part.StartsWith("[Error]:", StringComparison.Ordinal)
                ? part[8..].TrimStart() : part.TrimStart();
            if (pending != null && frame.StartsWith("at ", StringComparison.Ordinal))
            {
                decode |= frame.StartsWith(framer + "DecodeBodyLength(", StringComparison.Ordinal);
                encode |= frame.StartsWith(framer + "Encode(", StringComparison.Ordinal);
                continue;
            }
            Finish();
            if (part.StartsWith(prefix, StringComparison.Ordinal))
                pending = (int.Parse(part.AsSpan(prefix.Length), CultureInfo.InvariantCulture), utc);
        }
    }
    Finish();
}

sealed class Bucket(DateTime time)
{
    public long Count;
    public DateTime First = time;
    public DateTime Last = time;
}
