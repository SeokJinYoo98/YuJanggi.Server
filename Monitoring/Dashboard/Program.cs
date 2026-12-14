using System.Net;
using System.Security.Cryptography;
using System.Text;
using Monitoring;

try
{
    var password = Environment.GetEnvironmentVariable("YJ_WEB_PASSWORD");
    if (password is null || password.Length < 20) throw new InvalidOperationException();
    var expected = SHA256.HashData(Encoding.UTF8.GetBytes("monitor:" + password));
    var builder = WebApplication.CreateBuilder();
    builder.Logging.ClearProviders();
    builder.WebHost.ConfigureKestrel(server =>
    {
        server.Configure(new ConfigurationBuilder().Build());
        server.Listen(IPAddress.Loopback, 5187);
    });
    builder.Services.AddSingleton(_ => Database.Open(writer: false));
    builder.Services.AddRazorPages();
    var app = builder.Build();
    _ = app.Services.GetRequiredService<Npgsql.NpgsqlDataSource>();
    app.Use(async (context, next) =>
    {
        var response = context.Response;
        response.Headers.CacheControl = "no-store";
        response.Headers.ContentSecurityPolicy = "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'";
        var auth = context.Request.Headers.Authorization.ToString();
        var buffer = new byte[auth.Length];
        if (!auth.StartsWith("Basic ", StringComparison.OrdinalIgnoreCase)
            || !Convert.TryFromBase64String(auth[6..], buffer, out var length)
            || !CryptographicOperations.FixedTimeEquals(expected, SHA256.HashData(buffer.AsSpan(0, length))))
        {
            response.StatusCode = 401;
            response.Headers.WWWAuthenticate = "Basic realm=\"YuJanggi\", charset=\"UTF-8\"";
            return;
        }
        try { await next(); }
        catch when (!response.HasStarted)
        {
            response.StatusCode = 503;
            await response.WriteAsync("집계를 조회할 수 없습니다.");
        }
    });
    app.MapRazorPages();
    app.Lifetime.ApplicationStarted.Register(() => Console.WriteLine("http://127.0.0.1:5187/"));
    await app.RunAsync();
    return 0;
}
catch
{
    Console.Error.WriteLine("대시보드 설정 또는 시작 오류.");
    return 1;
}
