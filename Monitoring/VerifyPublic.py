"""Exercise the Collector without opening either PostgreSQL instance."""
import json
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parent
collector = root / "Collector/bin/Debug/net10.0/Collector.dll"
kst = timezone(timedelta(hours=9))
today = datetime.now(kst).date()
days = [(today - timedelta(days=i)).isoformat() for i in range(7, 0, -1)]


def check_schema(report):
    assert set(report) == {"sample", "generatedAt", "days", "sent", "unknown", "top"}
    assert type(report["sample"]) is bool
    assert datetime.fromisoformat(report["generatedAt"]).utcoffset() == kst.utcoffset(None)
    assert [d["date"] for d in report["days"]] == days
    for key in ("sent", "unknown"):
        assert type(report[key]) is int and report[key] >= 0
    for day in report["days"]:
        assert set(day) == {"date", "received"}
        n = day["received"]
        assert n is None or (type(n) is int and n >= 0)
    assert len(report["top"]) <= 5
    for row in report["top"]:
        assert set(row) == {"value", "count"}
        assert type(row["value"]) is int and -(2**31) <= row["value"] < 2**31
        assert type(row["count"]) is int and row["count"] > 0


with TemporaryDirectory() as folder:
    staging = Path(folder)
    output = staging / "report.json"
    env = {k: v for k, v in os.environ.items() if not k.startswith("YJ_")}

    def export(*, sample=False, fail=False):
        args = ["--public-sample", folder] if sample else ["--public-files", folder, folder]
        result = run(["dotnet", collector, *args], env=env, capture_output=True)
        assert (result.returncode == 0) == (not fail)
        if not fail:
            report = json.loads(output.read_bytes())
            check_schema(report)
            return report

    sample = export(sample=True)
    assert sample["sample"] and sample["top"][0] == {"value": 1195725856, "count": 20}
    assert sum(d["received"] or 0 for d in sample["days"]) == 47
    assert (sample["sent"], sample["unknown"]) == (3, 2)
    assert {None, 0}.issubset({d["received"] for d in sample["days"]})
    print("PASS sample totals, missing vs zero and JSON allowlist")

    for day in days:
        path = staging / (day + ".jsonl")
        path.touch()
    def initial_window(size):
        first = (today - timedelta(days=size)).isoformat()
        run(["dotnet", collector, "--public-files", folder, folder, first],
            check=True, env=env)
        data = json.loads(output.read_bytes())
        assert data["days"] == [{"date": day, "received": None} for day in days[7-size:]]
        assert (data["generatedAt"] is None) == (size == 0)

    for size in (0, 1, 3, 7):
        initial_window(size)
    print("PASS pending, first day, partial and full windows")
    ts = int(datetime.fromisoformat(days[-1] + "T12:00:00+09:00").timestamp()) * 1000000
    lines = []

    def emit(message, run_id="a"):
        lines.append(json.dumps({"__REALTIME_TIMESTAMP": str(ts + len(lines)),
                                 "_SYSTEMD_INVOCATION_ID": run_id * 32, "MESSAGE": message,
                                 "account": "private-canary", "token": "private-canary"}))

    emit("[Debug]: Host=private-canary;Password=private-canary")
    emit("[Client01]")
    emit("[Message]: Client connected: 192.0.2.10:9999")
    for method, invocation in [("DecodeBodyLength", "a"), ("DecodeBodyLength", "b"),
                               ("Encode", "a"), (None, "a")]:
        emit("[Client01]", invocation)
        emit("[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: 1195725856", invocation)
        if method:
            emit("[Error]:    at YuJanggi.Protocol.Framing.MessageFramer." + method + "(...)", invocation)
    path.write_text("\n".join(lines), encoding="utf-8")
    report = export()
    assert not report["sample"]
    assert report["top"] == [{"value": 1195725856, "count": 2}]
    assert (report["sent"], report["unknown"]) == (1, 1)
    saved = output.read_bytes()
    assert all(key not in saved for key in (b"private-canary", b"192.0.2.", b"Client01", b"MessageFramer"))
    print("PASS origin isolation, public schema and redaction")
    path.write_text("{", encoding="ascii")
    export(fail=True)
    assert output.read_bytes() == saved
    path.unlink()
    export(fail=True)
    assert output.read_bytes() == saved
    print("PASS malformed or missing input preserves prior JSON")
