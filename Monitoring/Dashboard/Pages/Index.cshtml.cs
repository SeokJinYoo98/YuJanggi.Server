using Microsoft.AspNetCore.Mvc.RazorPages;
using Monitoring;
using Npgsql;

namespace Dashboard.Pages;

public sealed class IndexModel(NpgsqlDataSource db) : PageModel
{
    public DateOnly End { get; } = Kst.Today.AddDays(-1);
    public DateOnly Start => End.AddDays(-6);
    public Dictionary<DateOnly, long> Days { get; } = new();
    public long Sent { get; private set; }
    public long Unknown { get; private set; }
    public record Row(int Value, long Count)
    {
        public Header Bytes { get; } = Header.Decode(Value);
        private bool Printable => !Bytes.Characters.Contains('·');
        private bool Known => Bytes.Characters is "GET␠" or "PUT␠";
        public string Meaning => Known ? Bytes.Meaning :
            Printable ? $"문자열 {Bytes.Characters}, 용도 미확인" : "미분류";
        public string Match => Known
            ? $"HTTP {Bytes.Characters[..3]} 요청의 시작 부분인 메서드 이름과 공백이 일치합니다."
            : Printable ? $"네 바이트는 ASCII 문자열 {Bytes.Characters}와 일치합니다."
                        : "표시할 수 없는 바이트가 포함되어 있으며 확인된 요청 형식과 일치하지 않습니다.";
        public string Limit => Known
            ? "이 값만으로는 전체 HTTP 요청인지, 어느 주소를 요청했는지, 공격 의도가 있었는지 알 수 없습니다."
            : "이 값만으로는 데이터의 용도나 사용된 프로토콜, 전송 의도를 알 수 없습니다.";
    }
    public List<Row> Top { get; private set; } = [];

    public async Task OnGetAsync(CancellationToken cancellation)
    {
        await using var cmd = db.CreateCommand("""
            SELECT d.day, e.value, e.hits, e.origin
            FROM monitor.days d LEFT JOIN monitor.errors e USING (day)
            WHERE d.day BETWEEN $1 AND $2
            ORDER BY d.day
            """);
        cmd.Parameters.Add(new NpgsqlParameter { Value = Start });
        cmd.Parameters.Add(new NpgsqlParameter { Value = End });
        await using var reader = await cmd.ExecuteReaderAsync(cancellation);
        var counts = new Dictionary<int, long>();
        while (await reader.ReadAsync(cancellation))
        {
            var date = reader.GetFieldValue<DateOnly>(0);
            Days.TryAdd(date, 0);
            if (reader.IsDBNull(1)) continue;
            var value = reader.GetInt32(1);
            var count = reader.GetInt64(2);
            switch (reader.GetString(3))
            {
                case "send": Sent += count; continue;
                case "receive": break;
                default: Unknown += count; continue;
            }
            Days[date] += count;
            counts[value] = counts.GetValueOrDefault(value) + count;
        }
        Top = counts.OrderByDescending(x => x.Value).ThenBy(x => x.Key).Take(5)
            .Select(x => new Row(x.Key, x.Value)).ToList();
    }
}
