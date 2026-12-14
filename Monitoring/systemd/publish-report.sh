#!/bin/bash
set -euo pipefail
umask 077
cd /var/lib/yujanggi-public
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND='ssh -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/yujanggi-public/known_hosts -i /var/lib/yujanggi-public/pages_key'
repo=git@github.com:SeokJinYoo98/YuJanggi-Pages.git
work=$(mktemp -d "$PWD/stage.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
git clone --quiet --depth=1 --single-branch --branch main --no-tags --no-checkout "$repo" "$work"
cd "$work"
git read-tree HEAD
python3 - <<'PY'
import datetime as dt
import json
from pathlib import Path

data = json.loads(Path('../report.json').read_bytes())
kst = dt.timezone(dt.timedelta(hours=9))
today = dt.datetime.now(kst).date()
start = dt.date(2026, 12, 15)
dates = [(today-dt.timedelta(days=i)).isoformat()
         for i in range(7, 0, -1) if today-dt.timedelta(days=i) >= start]

def check(ok):
    if not ok:
        raise SystemExit('Unexpected report format. Publication cancelled.')

def count(x):
    return type(x) is int and 0 <= x < 2**53

check(set(data) == {'sample','generatedAt','days','sent','unknown','top'})
check(data['sample'] is False and count(data['sent']) and count(data['unknown']))
check(type(data['days']) is list and [r['date'] for r in data['days']] == dates)
for row in data['days']:
    check(set(row) == {'date','received'} and (row['received'] is None or count(row['received'])))
check(type(data['top']) is list and len(data['top']) <= 5)
for row in data['top']:
    check(set(row) == {'value','count'} and count(row['count']) and row['count'] > 0)
    check(type(row['value']) is int and -(2**31) <= row['value'] < 2**31)
check(sum(x['count'] for x in data['top']) <= sum(r['received'] or 0 for r in data['days']))
if dates:
    stamp = dt.datetime.fromisoformat(data['generatedAt'])
    check(stamp.date() == today and stamp.utcoffset() == dt.timedelta(hours=9))
    data['generatedAt'] = stamp.isoformat()
else:
    check(data['generatedAt'] is None and not data['sent'] and not data['unknown'])
Path('report.json').write_text(json.dumps(data, separators=(',',':')),encoding='ascii')
PY
git add -- report.json
if git diff --cached --quiet; then exit 0; fi
test "$(git diff --cached --name-only)" = report.json
git -c user.name='YuJanggi Monitor' -c user.email='noreply@users.noreply.github.com' commit -q -m "chore: $(TZ=Asia/Seoul date -d yesterday +%F) 기준 수신 오류 집계 갱신"
git push --quiet origin HEAD:main
