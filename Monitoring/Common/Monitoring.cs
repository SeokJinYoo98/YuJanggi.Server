using System.Buffers.Binary;
using Npgsql;

namespace Monitoring;

public static class Kst
{
    public static readonly TimeSpan Offset = TimeSpan.FromHours(9);
    public static DateOnly Today => DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(Offset).DateTime);
    public static DateTimeOffset Start(DateOnly day) => new(day.ToDateTime(TimeOnly.MinValue), Offset);
}

public record Header(string Hex, string Characters, string Meaning)
{
    public static Header Decode(int value)
    {
        Span<byte> bytes = stackalloc byte[4];
        BinaryPrimitives.WriteInt32BigEndian(bytes, value);
        var characters = string.Concat(bytes.ToArray().Select(b => b switch
        {
            32 => '␠', >= 33 and <= 126 => (char)b, _ => '·'
        }));
        var meaning = characters switch
        {
            "GET␠" => "HTTP GET 요청 시작과 일치",
            "PUT␠" => "HTTP PUT 요청 시작과 일치",
            _ => "미분류"
        };
        return new(BitConverter.ToString(bytes.ToArray()).Replace('-', ' '), characters, meaning);
    }
}

public static class Database
{
    public static NpgsqlDataSource Open(bool writer)
    {
        var variable = writer ? "YJ_WRITE_DB" : "YJ_READ_DB";
        var settings = new NpgsqlConnectionStringBuilder(
            Environment.GetEnvironmentVariable(variable) ?? throw new InvalidOperationException());
        if (settings.Username != (writer ? "yj_collector" : "yj_dashboard")
            || string.IsNullOrEmpty(settings.Host) || string.IsNullOrEmpty(settings.Database))
            throw new InvalidOperationException();

        if (settings.Host is not ("localhost" or "127.0.0.1" or "::1"))
            settings.SslMode = SslMode.VerifyFull;
        settings.IncludeErrorDetail = false;
        settings.LogParameters = false;
        return NpgsqlDataSource.Create(settings.ConnectionString);
    }
}
