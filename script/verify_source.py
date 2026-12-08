"""在临时目录重建交付的源码，核对本机应用、安装包及重建产物。"""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


root = Path(__file__).resolve().parents[1]
dist = root / "dist"
app_name = "Puar.app"
archive = dist / "Puar-macOS.zip"
source = dist / "Puar-源码.zip"
binary = Path(app_name) / "Contents/MacOS/Puar"
finder = Path("Contents/PlugIns/PuarFinder.appex")
core = Path("Contents/Helpers/mihomo")
helper_binary = Path("Contents/Helpers/PuarHelper")
with tempfile.TemporaryDirectory(prefix="shoubian-independent-", dir="/private/tmp") as temporary:
    work = Path(temporary)
    checkout = work / "source/Puar"
    release = work / "release"
    subprocess.run(["/usr/bin/ditto", "-x", "-k", source, work / "source"], check=True)
    subprocess.run(["/usr/bin/ditto", "-x", "-k", archive, release], check=True)
    subprocess.run([checkout / "script/build_and_run.sh", "--package"], cwd=checkout, check=True,
                   env=dict(os.environ, CODE_SIGN_IDENTITY="-"))
    for folder in (dist, release, checkout / "dist"):
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", folder / app_name], check=True)
        with (folder / app_name / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        if info["CFBundleIdentifier"] != "com.shoubian.toolbox" or not os.access(folder / binary, os.X_OK):
            raise SystemExit("解压后的应用标识或可执行权限不正确。")
        extension = folder / app_name / finder
        plugin_info = plistlib.loads((extension / "Contents/Info.plist").read_bytes())
        if (plugin_info["NSExtension"]["NSExtensionPointIdentifier"] != "com.apple.FinderSync"
                or not os.access(extension / "Contents/MacOS/PuarFinder", os.X_OK)):
            raise SystemExit("安装包缺少可执行的访达扩展。")
        helper = folder / app_name / core
        version = subprocess.check_output([helper, "-v"], text=True)
        if "mihomo" not in version.lower() or "v1.19.34" not in version:
            raise SystemExit("安装包中的 Mihomo 核心版本不正确。")
    hashes = [digest(folder / binary) for folder in (dist, release, checkout / "dist")]
    package_hash = digest(archive)
    if hashes[0] != hashes[1]:
        raise SystemExit("安装包中的可执行文件与发布文件不一致。")
    signing = subprocess.run(["/usr/bin/codesign", "-dvv", dist / app_name], capture_output=True, text=True, check=True)
    byte_identical = package_hash == digest(checkout / "dist" / archive.name)
    if "Signature=adhoc" in signing.stderr and not byte_identical:
        raise SystemExit("临时签名的独立构建与发布文件不一致。")
    # 签名会影响 Mach-O 的 __LINKEDIT 映射大小。统一重签临时副本，使签名及其预留空间可比。
    manifests = []
    for number, folder in enumerate((dist, release, checkout / "dist")):
        app = folder / app_name
        manifest = {str(p.relative_to(app)): digest(p) for p in app.rglob("*")
                    if p.is_file() and "_CodeSignature" not in p.parts}
        for path, identifier in [(Path("Contents/MacOS/Puar"), "com.shoubian.toolbox"),
                                 (core, "com.shoubian.toolbox.mihomo"),
                                 (helper_binary, "com.shoubian.toolbox.helper"),
                                 (finder / "Contents/MacOS/PuarFinder", "com.shoubian.toolbox.finder")]:
            executable = work / f"unsigned-{number}-{path.name}"
            shutil.copyfile(app / path, executable)
            subprocess.run(["/usr/bin/codesign", "--remove-signature", executable], check=True)
            subprocess.run(["/usr/bin/codesign", "--sign", "-", "--identifier", identifier, executable], check=True)
            manifest[str(path)] = digest(executable)
        manifests.append(manifest)
    if not manifests[0] == manifests[1] == manifests[2]:
        raise SystemExit("独立构建的程序或资源与安装包不一致。")
    rebuild_source = [sys.executable, str(checkout / "script/package_source.py")]
    if (checkout / "dist/verification").is_dir():
        rebuild_source.append("--with-verification")
    subprocess.run(rebuild_source, cwd=checkout, check=True)
    source_hash = digest(source)
    if source_hash != digest(checkout / "dist" / source.name):
        raise SystemExit("解压后重新归档的源码 ZIP 与交付文件不一致。")
    report = {
        "applicationVersion": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
        "sourceArchiveSHA256": source_hash, "executableSHA256": hashes[0],
        "releaseArchiveSHA256": package_hash, "strictSignaturesVerified": 3,
        "extractedZIPExecutable": True, "independentBuildMatchesZIP": byte_identical,
        "independentPayloadMatches": True, "sourceRearchiveMatches": True,
    }
    # 将校验值写在源码包旁边，避免把源码包自身的哈希值纳入归档。
    (dist / "rebuild.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    (dist / "SHA256SUMS.txt").write_text(
        f"{package_hash}  {archive.name}\n{source_hash}  {source.name}\n{hashes[0]}  {binary.as_posix()}\n",
        encoding="utf-8",
    )
    print("独立源码构建的程序及资源与发布 ZIP 一致，三份应用都通过签名检查。")
