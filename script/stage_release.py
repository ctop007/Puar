"""在临时目录组装并签名 macOS 应用，再替换本机已有的构建。"""
import fcntl
import gzip
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile


def signing_identity(previous_apps):
    if os.environ.get("CODE_SIGN_IDENTITY"):
        return os.environ["CODE_SIGN_IDENTITY"]
    # 后续构建沿用原签名身份。若私钥已不可用，由 codesign 报错，以保留系统权限授权对应的身份。
    for previous in previous_apps:
        if previous.is_dir():
            details = subprocess.run(["/usr/bin/codesign", "-dvv", str(previous)],
                                     capture_output=True, text=True)
            lines = details.stderr.splitlines()
            if details.returncode == 0 and "Identifier=com.tiwei.puar" in lines:
                for line in lines:
                    if line.startswith("Authority="):
                        return line.removeprefix("Authority=")
    return "-"


def stage_mihomo(resources, host, helper, identity, stage):
    vendor = root / "Resources/Mihomo"
    assets = {
        "arm64": ("arm64", "1a7a20eca63fbbaec90137717465bfde488d0db2a3a79b8fadebf9b2545b6e4c"),
        "x86_64": ("amd64-compatible", "703bceaa494732fa456f47e6ac2f06bf0bc5593d4c927d5f61e10f1a31039c37"),
    }
    architectures = subprocess.check_output(["/usr/bin/lipo", "-archs", host], text=True).split()
    slices = []
    for arch in architectures:
        variant, expected = assets[arch]
        archive = vendor / f"mihomo-darwin-{variant}-v1.19.34.gz"
        if hashlib.sha256(archive.read_bytes()).hexdigest() != expected:
            raise SystemExit(f"Mihomo 核心与官方发布的 SHA256 不符：{archive.name}")
        thin = stage / f"mihomo-{arch}"
        with gzip.open(archive, "rb") as src, thin.open("wb") as dst:
            shutil.copyfileobj(src, dst)
        subprocess.run(["/usr/bin/lipo", thin, "-verify_arch", arch], check=True)
        slices.append(thin)
    helper.parent.mkdir()
    if len(slices) == 1:
        slices[0].rename(helper)
    else:
        subprocess.run(["/usr/bin/lipo", "-create", *slices, "-output", helper], check=True)
    helper.chmod(0o755)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity,
                    "--identifier", "com.tiwei.puar.mihomo", helper], check=True)
    notices = resources / "Mihomo"
    notices.mkdir()
    for name in ("LICENSE", "mihomo-v1.19.34-source.tar.gz"):
        shutil.copyfile(vendor / name, notices / name)


def binary_architectures(path):
    archs = subprocess.check_output(["/usr/bin/lipo", "-archs", str(path)], text=True).split()
    if not archs:
        raise SystemExit(f"未能识别可执行文件的 CPU 架构：{path}")
    return archs


binary, finder_binary = map(Path, sys.argv[1:3])
extra_args = sys.argv[3:]
package_filename = next((arg for arg in extra_args if not arg.startswith("--")), "Puar-macOS.zip")
package_only = "--package-only" in extra_args
expected_arch = next((arg.split("=", 1)[1] for arg in extra_args if arg.startswith("--expect-arch=")), None)
root = Path(__file__).resolve().parents[1]
dist = root / "dist"
dist.mkdir(exist_ok=True)
with (dist / ".build.lock").open("w") as lock, tempfile.TemporaryDirectory(dir=dist) as temp:
    fcntl.flock(lock, fcntl.LOCK_EX)
    stage = Path(temp)
    app = stage / "Puar.app"
    contents = app / "Contents"
    macos = contents / "MacOS"
    resources = contents / "Resources"
    macos.mkdir(parents=True)
    resources.mkdir()
    shutil.copyfile(binary, macos / "Puar")
    (macos / "Puar").chmod(0o755)
    subprocess.run(["/usr/bin/strip", "-S", str(macos / "Puar")], check=True)
    shutil.copyfile(root / "Resources/Info.plist", contents / "Info.plist")
    shutil.copyfile(root / "Resources/AppIcon.icns", resources / "AppIcon.icns")
    shutil.copyfile(root / "Resources/Assets.car", resources / "Assets.car")
    shutil.copyfile(root / "Resources/m1ddc-LICENSE.txt", resources / "m1ddc-LICENSE.txt")
    shutil.copytree(root / "Resources/AIProviders", resources / "AIProviders")
    for localization in ("zh-Hans.lproj", "en.lproj"):
        shutil.copytree(root / "Resources" / localization, resources / localization)
    identity = signing_identity([folder / name for name in (app.name, "手作.app")
                                 for folder in (dist, Path("/Applications"), Path.home() / "Applications")])
    stage_mihomo(resources, macos / "Puar", contents / "Helpers/mihomo", identity, stage)
    # 独立签名的单文件特权助手，不绑定 App Bundle 的 Info.plist 与应用组权限，可在 /Library/PrivilegedHelperTools 下通过 AMFI 校验。
    standalone_helper = contents / "Helpers/PuarHelper"
    shutil.copyfile(macos / "Puar", standalone_helper)
    standalone_helper.chmod(0o755)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity,
                    "--identifier", "com.tiwei.puar.helper", str(standalone_helper)], check=True)
    plugin = contents / "PlugIns/PuarFinder.appex"
    plugin_macos = plugin / "Contents/MacOS"
    plugin_macos.mkdir(parents=True)
    extension = plugin_macos / "PuarFinder"
    shutil.copyfile(finder_binary, extension)
    extension.chmod(0o755)
    subprocess.run(["/usr/bin/strip", "-S", extension], check=True)
    info = plistlib.loads((root / "Resources/Finder/Info.plist").read_bytes())
    host_info = plistlib.loads((contents / "Info.plist").read_bytes())
    for key in ("CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion"):
        info[key] = host_info[key]
    (plugin / "Contents/Info.plist").write_bytes(plistlib.dumps(info))

    # macOS 支持以实际签名团队开头的应用组。主程序与扩展使用完全相同的组。
    team = "group"
    if identity != "-":
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity, extension], check=True)
        signature = subprocess.run(["/usr/bin/codesign", "-dvv", extension], capture_output=True, text=True, check=True)
        for line in signature.stderr.splitlines():
            if line.startswith("TeamIdentifier=") and not line.endswith("=not set"):
                team = line.split("=", 1)[1]
    entitlements = {"com.apple.security.application-groups": [team + ".com.tiwei.puar.finder"]}
    host_rights, finder_rights = stage / "host.plist", stage / "finder.plist"
    host_rights.write_bytes(plistlib.dumps(entitlements))
    finder_rights.write_bytes(plistlib.dumps({**entitlements, "com.apple.security.app-sandbox": True}))
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity, "--entitlements", finder_rights, plugin], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity,
                    "--entitlements", host_rights, "--identifier", "com.tiwei.puar", str(app)], check=True)
    host_archs = set(binary_architectures(macos / "Puar"))
    if expected_arch and host_archs != {expected_arch}:
        raise SystemExit(f"主程序架构校验未通过：期望单架构 [{expected_arch}]，实际为 {sorted(host_archs)}。")
    for component in (contents / "Helpers/mihomo", standalone_helper, extension):
        if set(binary_architectures(component)) != host_archs:
            raise SystemExit(f"应用包内组件架构不一致：{component.name} 与主程序架构 {sorted(host_archs)} 不匹配。")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)

    package = stage / package_filename
    with zipfile.ZipFile(package, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                entry = zipfile.ZipInfo(path.relative_to(stage).as_posix(), (2000, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = path.stat().st_mode << 16
                archive.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)

    if not package_only:
        previous = stage / "previous.app"
        destination = dist / app.name
        if destination.exists():
            destination.rename(previous)
        try:
            app.rename(destination)
        except OSError:
            if previous.exists():
                previous.rename(destination)
            raise
    os.replace(package, dist / package.name)
