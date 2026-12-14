using System.Globalization;
using Monitoring;
using Npgsql;

if (args.FirstOrDefault()?.StartsWith("--public-", StringComparison.Ordinal) == true)
    return await PublicReport.Export(args);

if (args is not [_, "--journal"] and not [_, "--file", _])
{
    Console.Error.WriteLine("Collector yyyy-MM-dd|yesterday --journal | --file <journal.jsonl>");
    return 2;
}

var day = Kst.Today.AddDays(-1);
if (args[0] != "yesterday" &&
    !DateOnly.TryParseExact(args[0], "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out day))
    return 2;

var report = new Daily(day);
try
{
    await report.Load(args.Length == 3 ? args[2] : null);
}
catch
{
    Console.Error.WriteLine("로그 조회 또는 형식 오류. 저장하지 않았습니다.");
    return 1;
}

var totals = report.Totals;
if (!report.Seen)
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
