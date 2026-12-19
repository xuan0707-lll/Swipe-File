"""Finish a private Windows build on the Mac without sending the IPA to CI."""
import argparse
import hashlib
import io
from pathlib import Path
import plistlib
import shutil
from zipfile import ZIP_STORED, ZipFile


def finish(stage: Path, ipa: Path, output: Path, signer_sha256: str):
    prefix = "InspirationNext/"
    target = prefix + "Inspiration-iPhone.ipa"
    phone = ipa.read_bytes()
    digest = hashlib.sha256(phone).hexdigest()
    with ZipFile(stage) as win:
        names = [s.casefold() for s in win.namelist()]
        if len(names) != len(set(names)) or target.casefold() in names or win.testzip():
            raise ValueError("Invalid or already assembled Windows archive")
        flutter = win.read(prefix + "data/app.so")
        helper = win.read(prefix + "SwipeFileSigner.exe")
        if (not win.read(prefix + "inspiration_next.exe").startswith(b"MZ")
                or not helper.startswith(b"MZ") or not win.read(prefix + "Sidelight-LICENSE")
                or hashlib.sha256(helper).hexdigest() != signer_sha256
                or not all(h.encode("ascii") in flutter for h in (signer_sha256, digest))):
            raise ValueError("Windows preview and pinned iPhone resources disagree")
    with ZipFile(io.BytesIO(phone)) as app:
        for name in app.namelist():
            if name.lower().endswith((".mobileprovision", ".p12", ".pem", ".key", ".p8", ".vault")):
                raise ValueError("The input must be an unsigned companion")
        base = "Payload/Runner.app/"
        for part, suffix in (("", ""), ("PlugIns/InspirationControl.appex/", ".Control")):
            folder = base + part
            info = plistlib.loads(app.read(folder + "Info.plist"))
            if (info["CFBundleIdentifier"] != "com.inspirationinbox.inspirationNext" + suffix
                    or "iPhoneOS" not in info["CFBundleSupportedPlatforms"]
                    or folder + info["CFBundleExecutable"] not in app.namelist()
                    or folder + "_CodeSignature/CodeResources" in app.namelist()):
                raise ValueError("Unexpected app or control extension")
    with output.open("x+b") as dest:
        try:
            with stage.open("rb") as src:
                shutil.copyfileobj(src, dest)
            with ZipFile(dest, "a") as package:
                package.writestr(target, phone, compress_type=ZIP_STORED)
        except Exception:
            dest.close()
            output.unlink()
            raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("stage", "ipa", "output"):
        parser.add_argument(field, type=Path)
    parser.add_argument("--signer-sha256", required=True)
    args = parser.parse_args()
    finish(args.stage, args.ipa, args.output, args.signer_sha256)
