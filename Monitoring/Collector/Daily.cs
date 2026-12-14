using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using Monitoring;

sealed class Daily(DateOnly day)
{
    public Dictionary<(int Value, string Origin), Bucket> Totals { get; } = new();
    public bool Seen { get; private set; }

    public async Task Load(string? path)
    {
        if (path != null)
        {
            using var file = new StreamReader(path, new UTF8Encoding(false, true));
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
                    "-o", "json", "--output-fields=MESSAGE,_SYSTEMD_INVOCATION_ID",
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

    public async Task Read(TextReader reader)
    {
        const string prefix = "[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: ";
        const string framer = "at YuJanggi.Protocol.Framing.MessageFramer.";
        (int Value, DateTime Time)? pending = null;
        string? pendingRun = null;
        var decode = false;
        var encode = false;
        var start = Kst.Start(day).UtcDateTime;
        var end = start.AddDays(1);

        void Finish()
        {
            if (pending is not { } error) return;
            var origin = decode == encode ? "unknown" : decode ? "receive" : "send";
            var key = (error.Value, origin);
            if (!Totals.TryGetValue(key, out var bucket))
                Totals[key] = bucket = new Bucket(error.Time);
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
            Seen = true;
            var run = root.TryGetProperty("_SYSTEMD_INVOCATION_ID", out var id) ? id.GetString() : null;
            if (pending != null && pendingRun != run) Finish();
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
                {
                    pending = (int.Parse(part.AsSpan(prefix.Length), CultureInfo.InvariantCulture), utc);
                    pendingRun = run;
                }
            }
        }
        Finish();
    }
}

sealed class Bucket(DateTime time)
{
    public long Count;
    public DateTime First = time;
    public DateTime Last = time;
}
