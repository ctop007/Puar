"""归档 Puar 的源码、测试、设计交接资料和构建脚本。"""
from pathlib import Path
import argparse
import os
import stat
import zipfile

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description="归档 Puar 源码与设计交接")
parser.add_argument("--with-verification", action="store_true", help="同时收录 dist/verification 下的本机验收结果")
options = parser.parse_args()
dist = root / "dist"
dist.mkdir(exist_ok=True)
destination = dist / "Puar-源码.zip"
members = [root / name for name in ("Package.swift", "README.md", ".gitignore")]
local_environment = root / ".codex/environments/environment.toml"
if local_environment.exists():
    members.append(local_environment)
folders = ["Resources", "Sources", "Tests", "script", "docs", "design"]
if options.with_verification:
    folders.append("dist/verification")
for folder in folders:
    members.extend(p for p in (root / folder).rglob("*")
                   if p.is_file() and p.name != ".DS_Store" and "__pycache__" not in p.parts)
temporary = dist / (".source-" + str(os.getpid()) + ".zip")
try:
    with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in sorted(members):
            entry = zipfile.ZipInfo("Puar/" + path.relative_to(root).as_posix(), (2000, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (stat.S_IFREG | (0o755 if os.access(path, os.X_OK) else 0o644)) << 16
            archive.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
    os.replace(temporary, destination)
finally:
    temporary.unlink(missing_ok=True)
print(destination)
