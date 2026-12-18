"""Build and install iTools without changing a user's branch or signing identity."""
import argparse
from dataclasses import dataclass
from datetime import datetime
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
DESTINATION = Path("/Applications/iTools.app")
REPOSITORY = "https://github.com/wtone/itools.git"
TAG = re.compile(r"v(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")


def output(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def tagged_source(tag, directory):
    if not TAG.fullmatch(tag):
        raise ValueError("仅接受 vX.Y.Z 格式的版本标签，例如 v0.18.0。")
    ref = "refs/tags/" + tag
    origin = subprocess.run(["git", "remote", "get-url", "origin"], cwd=ROOT, capture_output=True, text=True)
    remote = REPOSITORY
    if origin.stdout.strip() in (REPOSITORY, "git@github.com:wtone/itools.git", REPOSITORY[:-4]):
        commit = subprocess.run(["git", "rev-parse", "--verify", "-q", ref + "^{commit}"],
                                cwd=ROOT, text=True, capture_output=True)
        if commit.returncode == 0 and subprocess.run(
            ["git", "merge-base", "--is-ancestor", commit.stdout.strip(), "refs/remotes/origin/master"],
            cwd=ROOT, stderr=subprocess.DEVNULL
        ).returncode == 0:
            remote, ref = ROOT, commit.stdout.strip()
    # Fetch the exact tag or known local commit in an independent temporary repository.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0")
    directory.mkdir()
    for args in (["init", "-q", "--template="],
                 ["fetch", "--depth=1", "--no-tags", "--no-recurse-submodules", remote, ref],
                 ["checkout", "-q", "--detach", "FETCH_HEAD"]):
        subprocess.run(["git", *args], cwd=directory, env=env, check=True)
    print(f"构建 {tag} · {output('git', 'rev-parse', 'HEAD', cwd=directory, env=env)}")
    # Keep keychain handling in the installer checkout, even for earlier tags.
    signer = directory / "scripts/sign.py"
    if signer.resolve() != signer or not signer.is_file():
        raise ValueError("版本源码中的签名脚本路径异常。")
    shutil.copy2(ROOT / "scripts/sign.py", signer)
    return directory


@dataclass(frozen=True)
class Package:
    version: str
    build: int
    requirement: str
    cdhash: str


def inspect(app):
    if app.is_symlink():
        raise ValueError(f"不覆盖符号链接 {app}")
    if not app.exists():
        return None
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "app.itools.mac" or info["CFBundleExecutable"] != "ITools":
        raise ValueError(f"应用标识或可执行文件不符，拒绝覆盖 {app}")
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
    details = output("codesign", "-d", "-r-", "--verbose=4", app, stderr=subprocess.STDOUT)
    requirement = next((s[len("designated => "):] for s in details.splitlines()
                        if s.startswith("designated => ")), "")
    if "Signature=adhoc" in details or "cdhash " in requirement:
        requirement = ""
    digest = re.search(r"(?m)^CDHash=([0-9a-fA-F]+)$", details)
    if not digest:
        raise ValueError(f"无法读取代码签名 {app}")
    return Package(info["CFBundleShortVersionString"], int(info["CFBundleVersion"]), requirement, digest[1])


def compare(old, new, allow_change):
    if not new or not new.requirement:
        raise ValueError("待安装包未使用可识别的固定签名，拒绝安装。")
    if old:
        print(f"已安装 {old.version} ({old.build}) · {old.requirement or '临时签名或无法识别的身份'}")
    print(f"新构建 {new.version} ({new.build}) · {new.requirement}")
    if old and old.requirement != new.requirement:
        print("警告：签名身份将发生变化。屏幕录制、辅助功能和麦克风等权限可能需要重新授权。", file=sys.stderr)
        if not allow_change:
            raise ValueError("已停止，原应用保持不变。确认接受后，重新运行时添加 --allow-signature-change。")
    elif old:
        print("新旧应用的签名要求一致。")


def build(source, tag, stage, old):
    base = int(plistlib.loads((source / "Resources/Info.plist").read_bytes())["CFBundleVersion"])
    number = str(max(base, old.build if old else 0) + 1)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "ITOOLS_RELEASE_"))}
    env.pop("ARCH", None)
    arch = output(ROOT / "scripts/target-arch.sh", env=env)
    env.update(CONFIGURATION="release", ARCH=arch)
    command = ["./scripts/build.sh"]
    if tag:
        env.update(ITOOLS_RELEASE_STAGE=str(stage), ITOOLS_RELEASE_VERSION=tag[1:], ITOOLS_RELEASE_BUILD=number)
    else:
        command.extend(["--local-stage", stage, number])
    subprocess.run(command, cwd=source, env=env, check=True)
    app = stage / "iTools.app"
    new = inspect(app)
    if not new or new.build != int(number) or (tag and new.version != tag[1:]):
        raise ValueError("构建版本与预期不符。")
    if output("lipo", "-archs", app / "Contents/MacOS/ITools") != arch:
        raise ValueError("构建结果与本机架构不匹配。")
    return new


def backup_installed(app, backups, old):
    backups.mkdir(mode=0o700, parents=True, exist_ok=True)
    archive = backups / f"iTools-{old.build}-{datetime.now():%Y%m%d-%H%M%S-%f}.zip"
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive], check=True)
    subprocess.run(["unzip", "-tq", archive], check=True)
    print(f"已备份旧版到 {archive}")
    return archive


def check_permissions(app):
    report = json.loads(output(app / "Contents/MacOS/ITools", "--permission-check", timeout=20))
    if Path(report["application"]).resolve() != app.resolve():
        raise ValueError("权限报告来自其他路径。")
    for key, label in [("screen", "屏幕录制"), ("accessibility", "辅助功能"), ("eventPosting", "发送事件")]:
        print(label, "已授权" if report[key] else "未授权")
    print("麦克风", {0: "未请求", 1: "受限制", 2: "未授权", 3: "已授权"}.get(report["microphone"], "未知"))


def install(app, destination, old, new, helper, backups):
    # Stage on the destination volume. Never merge old files into the new bundle.
    staging = Path(tempfile.mkdtemp(prefix=".itools-install-", dir=destination.parent))
    incoming = staging / "incoming.bundle"
    previous = staging / "previous.bundle"
    completed = False
    archive = None
    try:
        subprocess.run(["ditto", app, incoming], check=True)
        if inspect(incoming) != new or inspect(destination) != old:
            raise ValueError("构建包或已安装应用发生变化，操作已停止。")
        archive = backup_installed(destination, backups, old) if old else None
        running = output(helper, "quit", destination) == "running"
        if inspect(destination) != old:
            raise ValueError("退出期间安装目录有变动，未覆盖。")
        try:
            if old:
                destination.rename(previous)
            incoming.rename(destination)
            if inspect(destination) != new:
                raise ValueError("安装后签名校验不一致。")
            check_permissions(destination)
            subprocess.run([helper, "launch", destination], check=True)
            completed = True
        except BaseException:
            if not incoming.exists() and destination.exists():
                output(helper, "quit", destination)
                destination.rename(incoming)
            if previous.exists():
                previous.rename(destination)
            if running and old:
                subprocess.run([helper, "launch", destination], check=True)
            print("安装中断，已恢复原安装状态。", file=sys.stderr)
            raise
    finally:
        if archive and previous.exists() and not completed:
            print(f"未能自动回退，原应用保留在 {previous}。\n请先退出 iTools，将当前应用移开，"
                  f"解压 {archive}，把其中的 iTools.app 放回 {destination.parent}。", file=sys.stderr)
        else:
            shutil.rmtree(staging)


def main():
    parser = argparse.ArgumentParser(prog="scripts/install-local.sh", allow_abbrev=False,
                                     description="使用本机固定签名构建、备份并安装到 /Applications/iTools.app。")
    parser.add_argument("--version", metavar="vX.Y.Z", help="按官方标签构建，默认使用当前工作区")
    parser.add_argument("--check", action="store_true", help="仅构建及检查，不退出、安装或启动应用")
    parser.add_argument("--stage", type=Path, metavar="DIR", help="配合 --check，将构建包保留到指定空目录")
    parser.add_argument("--allow-signature-change", action="store_true",
                        help="接受签名变化及可能需要重新授权的风险，仅允许安装固定签名包")
    args = parser.parse_args()
    if args.version is not None and not TAG.fullmatch(args.version):
        parser.error("仅接受 vX.Y.Z 格式的版本标签，例如 v0.18.0。")
    if args.stage and not args.check:
        parser.error("--stage 必须与 --check 一起使用。")
    if args.stage and (DESTINATION.parent in args.stage.resolve().parents or
                       any(item.suffix == ".app" for item in args.stage.resolve().parents)):
        parser.error("--stage 请使用应用程序目录和应用包以外的空目录。")
    if os.environ.get("SIGN_IDENTITY") == "-" or os.environ.get("ALLOW_ADHOC_SIGNING") == "1":
        parser.error("不允许临时签名。请取消 SIGN_IDENTITY=- 和 ALLOW_ADHOC_SIGNING=1。")
    if not os.environ.get("SIGN_IDENTITY") and not (
        Path.home() / "Library/Application Support/iTools Development/Signing/identity.json"
    ).is_file():
        parser.error("没有本机固定签名。首次使用请运行 python3 scripts/setup-local-signing.py，或指定 SIGN_IDENTITY。")
    cache = ROOT / ".build"
    cache.mkdir(exist_ok=True)
    with (cache / "install-local.lock").open("a") as lock, tempfile.TemporaryDirectory(dir=cache) as temp:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.error("另一个本机安装或构建检查仍在运行，请稍后再试。")
        work = Path(temp)
        stage = args.stage.resolve() if args.stage else work / "stage"
        stage.mkdir(parents=True, exist_ok=True)
        if any(stage.iterdir()):
            parser.error("--stage 需要空目录。")
        old = inspect(DESTINATION)
        source = tagged_source(args.version, work / "source") if args.version else ROOT
        new = build(source, args.version, stage, old)
        compare(old, new, args.allow_signature_change)
        if args.check:
            print("检查通过，未安装或重启。")
            return
        helper = work / "lifecycle"
        subprocess.run(["xcrun", "swiftc", "-module-cache-path", cache / "module-cache",
                        ROOT / "scripts/install-lifecycle.swift", "-o", helper], check=True)
        install(stage / "iTools.app", DESTINATION, old, new, helper, cache / "install-backups")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
        sys.exit(f"本机安装未完成：{error}")
