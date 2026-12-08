"""Verify both installed versions and the exact synthetic record across an isolated upgrade."""
import hashlib
import json
import plistlib
import sqlite3
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
work = Path(sys.argv[1]).resolve()
mode = sys.argv[2]
if work.parent != Path('/private/tmp') or not work.name.startswith('shoubian-round2.'):
    raise SystemExit('升级夹具目录不符')
receipt = root / 'dist/verification/1.0.1/release/version-upgrade.json'
database = work / 'home/Library/Application Support/Shoubian/organizer.sqlite'
with sqlite3.connect(database.as_uri() + '?mode=ro', uri=True) as db:
    rows = db.execute('SELECT id, payload FROM records ORDER BY id').fetchall()
if len(rows) != 1 or json.loads(rows[0][1])['title'] != '青桥验收稿':
    raise SystemExit('没有读到旧版写入的唯一合成待办')
record_hash = hashlib.sha256(rows[0][0].encode() + rows[0][1]).hexdigest()

def verify(app, reference):
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    binary = Path('Contents/MacOS') / info['CFBundleExecutable']
    digest = hashlib.sha256((app / binary).read_bytes()).hexdigest()
    if (reference / binary).read_bytes() != (app / binary).read_bytes():
        raise SystemExit('安装的版本与对应交付二进制不同')
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    return {'version': info['CFBundleShortVersionString'], 'build': info['CFBundleVersion'],
            'executableSHA256': digest, 'strictSignature': True}

apps = work / 'Applications'
old = root / 'dist/rollback/1.0.0/手作.app'
new = root / 'dist/Puar.app'
if mode in ('before', 'read'):
    results = {'before': verify(apps / '手作.app', old), 'oldRecordSHA256': record_hash}
else:
    results = json.loads(receipt.read_text())
    if record_hash != results['oldRecordSHA256']:
        raise SystemExit('旧资料已改变')
    if mode == 'after':
        backups = list(apps.glob('Puar-更新前-*.app'))
        if len(backups) != 1:
            raise SystemExit('没有唯一的旧版回退副本')
        results.update(after=verify(apps / 'Puar.app', new), backup=verify(backups[0], old),
                       afterRecordSHA256=record_hash)
    elif mode == 'uninstall':
        trash = list((work / 'Trash').glob('Puar-卸载-*/Puar.app'))
        if list(apps.glob('*.app')) or len(trash) != 1:
            raise SystemExit('卸载后安装目录或临时废纸篓不符')
        backup, = trash[0].parent.glob('Puar-更新前-*.app')
        results.update(uninstalledApp=verify(trash[0], new), uninstalledBackup=verify(backup, old),
                       afterUninstallRecordSHA256=record_hash)
receipt.parent.mkdir(exist_ok=True, parents=True)
receipt.write_text(json.dumps(results, ensure_ascii=False, indent=2) + '\n')
