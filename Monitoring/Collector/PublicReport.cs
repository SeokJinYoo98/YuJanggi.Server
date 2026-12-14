using System.Text.Json;
using Monitoring;

static class PublicReport
{
    // Only these typed fields leave the collector. No journal-derived free text.
    private record Day(DateOnly Date, long? Received);
    private record Frequency(int Value, long Count);
    private record Snapshot(bool Sample, DateTimeOffset GeneratedAt, List<Day> Days,
        long Sent, long Unknown, Frequency[] Top);

    public static async Task<int> Export(string[] args)
    {
        if (args is not ["--public-sample", _] and not ["--public-journal", _]
            and not ["--public-files", _, _])
        {
            Console.Error.WriteLine("Collector --public-sample|--public-journal outputDir | --public-files outputDir inputDir");
            return 2;
        }
        try
        {
            bool sample = args[0] == "--public-sample";
            var days = new List<Day>();
            var counts = new Dictionary<int, long>();
            long sent = 0, unknown = 0;
            var today = Kst.Today;
            for (var i = 7; i > 0; i--)
            {
                var date = today.AddDays(-i);
                var daily = new Daily(date);
                if (sample) await daily.Read(new StringReader(Demo.Journal(date)));
                else await daily.Load(args.Length == 3 ? Path.Combine(args[2], $"{date:yyyy-MM-dd}.jsonl") : null);

                long received = 0;
                foreach (var ((value, origin), bucket) in daily.Totals)
                {
                    switch (origin)
                    {
                        case "send": sent += bucket.Count; break;
                        case "unknown": unknown += bucket.Count; break;
                        case "receive":
                            received += bucket.Count;
                            counts[value] = counts.GetValueOrDefault(value) + bucket.Count;
                            break;
                        default: throw new InvalidDataException();
                    }
                }
                days.Add(new(date, daily.Seen ? received : null));
            }

            if (days.All(d => d.Received == null)) throw new InvalidDataException();
            var top = counts.OrderByDescending(x => x.Value).ThenBy(x => x.Key)
                .Take(5).Select(x => new Frequency(x.Key, x.Value)).ToArray();
            var snapshot = new Snapshot(sample, DateTimeOffset.UtcNow.ToOffset(Kst.Offset), days,
                sent, unknown, top);
            var json = JsonSerializer.SerializeToUtf8Bytes(snapshot, JsonSerializerOptions.Web);
            var output = Path.Combine(args[1], "report.json");
            var temp = output + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                await File.WriteAllBytesAsync(temp, json);
                File.Move(temp, output, overwrite: true);
            }
            finally { File.Delete(temp); }
            return 0;
        }
        catch
        {
            Console.Error.WriteLine("공개 집계 실패. 기존 report.json을 유지합니다.");
            return 1;
        }
    }
}
