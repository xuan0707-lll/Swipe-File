#!/usr/bin/env python3
"""Xcode personal-device check. Sign and install only when explicitly requested."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from build import ROOT, verify_actions

BUNDLE = "com.inspirationinbox.inspirationNext"


def query_phones():
    devices = subprocess.run(["xcrun", "xcdevice", "list", "--timeout", "4"],
                             capture_output=True, check=True)
    return [d for d in json.loads(devices.stdout)
            if not d.get("simulator") and d.get("platform", "").endswith("iphoneos")
            and (d.get("modelCode", "").startswith("iPhone") or
                 d.get("modelName", "").startswith("iPhone"))]


def inspect_phone():
    phones = query_phones()
    if not phones:
        raise ValueError("Xcode 尚未发现 iPhone。iOS 27 及以上可在同一 Wi-Fi 下用 Device Hub 首次配对。")
    # Xcode may know offline phones, or see the same phone over two transports.
    ready = [p for p in phones if p.get("available") is True]
    if not ready:
        raise ValueError("已发现 iPhone，尚未就绪。请检查解锁、信任电脑和开发者模式提示。")
    identifiers = {p.get("identifier") for p in ready}
    if any(not isinstance(i, str) or not i.strip() for i in identifiers):
        raise ValueError("Xcode 未返回有效的 iPhone 标识，已停止。")
    if len(identifiers) != 1:
        raise ValueError("Xcode 同时发现多台可用的 iPhone，请只连接目标手机。")
    print("Xcode 已确认一台可用的 iPhone。", flush=True)
    return identifiers.pop()


def verify_install(udid):
    data = subprocess.run(["xcrun", "devicectl", "device", "info", "apps", "--device", udid,
                           "--bundle-id", BUNDLE, "--json-output", "-", "--timeout", "20"],
                          capture_output=True, check=True)
    apps = json.loads(data.stdout)["result"]["apps"]
    if not any(app.get("bundleIdentifier") == BUNDLE for app in apps):
        raise ValueError("设备未返回新版的安装记录。")
    print("已在 iPhone 上确认新版安装记录。", flush=True)


def install(udid, *, generic=False):
    app = ROOT / "app"
    base = ROOT / "dist/ios"
    base.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(prefix="inspiration-device-") as scratch:
        dd = Path(scratch) / "DerivedData"
        destination = "generic/platform=iOS" if generic else "platform=iOS,id=" + udid
        command = ["xcrun", "xcodebuild", "-workspace", "ios/Runner.xcworkspace", "-scheme",
                   "Runner", "-configuration", "Release", "-destination", destination,
                   "-derivedDataPath", str(dd), "-allowProvisioningUpdates",
                   *([] if generic else ["-allowProvisioningDeviceRegistration"]), "CODE_SIGN_STYLE=Automatic",
                   "CODE_SIGN_IDENTITY=Apple Development", "build"]
        print("正在为已连接的 iPhone 自动签名并构建。", flush=True)
        built = subprocess.run(command, cwd=app, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if built.returncode:
            for line in [t for t in built.stdout.splitlines() if "error:" in t.lower()][-6:]:
                line = re.sub(r"name:[^,}]+", "name:[iPhone]", line.replace(udid, "[iPhone]"))
                print(re.sub(r"[A-Z0-9]{10,}|[\w.+-]+@[\w.-]+", "[已隐藏]", line)[:300])
            raise ValueError("真机签名构建未通过。")
        bundle = dd / "Build/Products/Release-iphoneos/Runner.app"
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != BUNDLE or "iPhoneOS" not in info["CFBundleSupportedPlatforms"]:
            raise ValueError("拒绝安装不属于新版的包。")
        verify_actions(bundle)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(bundle)], check=True)
        profile = subprocess.run(["security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")],
                                 capture_output=True, check=True)
        data = plistlib.loads(profile.stdout)
        if udid not in data.get("ProvisionedDevices", []):
            raise ValueError("描述文件不含目标 iPhone。")
        control = bundle / "PlugIns/InspirationControl.appex"
        subprocess.run(["codesign", "--verify", "--strict", str(control)], check=True)
        nested_profile = subprocess.run(
            ["security", "cms", "-D", "-i", str(control / "embedded.mobileprovision")],
            capture_output=True, check=True)
        widget = plistlib.loads(nested_profile.stdout)
        if (udid not in widget.get("ProvisionedDevices", [])
                or not data.get("TeamIdentifier")
                or widget.get("TeamIdentifier") != data["TeamIdentifier"]):
            raise ValueError("控制中心扩展与 App 的签名团队或目标设备不一致。")
        target = Path(tempfile.mkdtemp(dir=base, prefix="personal-")) / "Runner.app"
        shutil.move(str(bundle), str(target))
        expiry = min(data["ExpirationDate"], widget["ExpirationDate"])
        print("App 和控制中心扩展签名验证通过，最早截止日期（UTC）", expiry.date(), flush=True)
        if inspect_phone() != udid:
            raise ValueError("连接的 iPhone 已改变，请重新确认。")
        print("正在安装新版。", flush=True)
        subprocess.run(["xcrun", "devicectl", "device", "install", "app", "--device", udid,
                        str(target), "--timeout", "90"], capture_output=True, check=True)
        verify_install(udid)
        subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", udid,
                        BUNDLE, "--timeout", "30"], capture_output=True, check=True)
        print("iPhone 已接受启动请求。")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--install", action="store_true", help="签名并安装到唯一一台已连接的实体 iPhone")
    parser.add_argument("--generic", action="store_true", help="设备已注册时用通用 iOS 目标编译，安装前仍核对设备")
    args = parser.parse_args()
    try:
        udid = inspect_phone()
        if args.install:
            install(udid, generic=args.generic)
    except subprocess.CalledProcessError as e:
        if e.stderr:
            msg = e.stderr.decode("utf-8", errors="replace")
            for key in ["Developer Mode", "locked", "trust", "provisioning", "pairing", "passcode",
                        "disk image", "personalization", "timed out", "network", "signature", "12040", "12051"]:
                if key.lower() in msg.lower():
                    print("设备反馈", key)
        print("未能完成", " ".join(e.cmd[:3]), "步骤。", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as e:
        print(str(e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
