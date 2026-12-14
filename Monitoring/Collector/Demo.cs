using System.Text;
using System.Text.Json;
using Monitoring;

static class Demo
{
    public static string Journal(DateOnly date)
    {
        int[] daily = [9, 4, 12, 0, 7, 0, 15];
        int[] values = [1195725856, 1347769376, 1751477360, 1094861636, -1];
        int[] order = [0,1,0,2,0,3,1,0,4,2,0,1,3,0,1];
        var lines = new StringBuilder();
        var time = Kst.Start(date).ToUnixTimeSeconds();
        var run = Guid.NewGuid().ToString("N");
        void Emit(string message) => lines.AppendLine(JsonSerializer.Serialize(new {
            __REALTIME_TIMESTAMP = (++time * 1000000).ToString(), _SYSTEMD_INVOCATION_ID = run, MESSAGE = message
        }));
        void Error(int i, int value, string? method)
        {
            var client = $"[Client{i+1:D2}]";
            Emit(client);
            Emit($"[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: {value}");
            if (method != null) Emit($"[Error]:    at YuJanggi.Protocol.Framing.MessageFramer.{method}(...)");
        }
        if (date.DayOfWeek == DayOfWeek.Wednesday) return "";
        Emit("[Message]: YuJanggi Server started.");
        for (int i = 0; i < daily[(int)date.DayOfWeek]; i++)
            Error(i, values[order[i]], "DecodeBodyLength");
        if (date.DayOfWeek is DayOfWeek.Monday or DayOfWeek.Tuesday or DayOfWeek.Thursday)
            Error(20, values[0], "Encode");
        if (date.DayOfWeek is DayOfWeek.Saturday or DayOfWeek.Sunday)
            Error(21, values[0], null);
        return lines.ToString();
    }
}
