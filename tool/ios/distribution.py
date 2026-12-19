"""Local App Store Connect export and package checks. Never uploads an app."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

from build import ROOT, developer_dir, verify_actions


APP_ID = 'com.inspirationinbox.inspirationNext'


def check_profile(profile, bundle_id, team):
    entitlements = profile['Entitlements']
    if profile.get('LocalProvision') or 'ProvisionedDevices' in profile:
        raise ValueError('签名仅允许指定设备安装，不能用于 TestFlight 外部测试。')
    if profile.get('ProvisionsAllDevices') or entitlements.get('get-task-allow') is not False:
        raise ValueError('企业或调试签名不能用于 App Store Connect。')
    expiry = profile['ExpirationDate']
    if expiry.tzinfo is None:
        expiry = expiry.replace(tzinfo=timezone.utc)
    if expiry <= datetime.now(timezone.utc):
        raise ValueError('分发描述文件已过期。')
    if profile.get('TeamIdentifier') != [team] or not any(
            entitlements.get('application-identifier') == f'{prefix}.{bundle_id}'
            for prefix in profile['ApplicationIdentifierPrefix']):
        raise ValueError('分发描述文件与应用或签名团队不匹配。')
    if bundle_id == APP_ID and not entitlements.get('beta-reports-active'):
        raise ValueError('缺少 TestFlight 分发授权。')


def profile_for(bundle):
    data = subprocess.check_output(['/usr/bin/security', 'cms', '-D', '-i',
                                    bundle / 'embedded.mobileprovision'])
    return plistlib.loads(data)


def check_ipa(ipa, expected_team=None):
    with tempfile.TemporaryDirectory(prefix='inspiration-check-') as tmp:
        with zipfile.ZipFile(ipa) as package:
            package.extractall(tmp)
        apps = list((Path(tmp) / 'Payload').glob('*.app'))
        if len(apps) != 1:
            raise ValueError('安装包应当只含一个主应用。')
        app, = apps
        control = app / 'PlugIns/InspirationControl.appex'
        info = plistlib.loads((app / 'Info.plist').read_bytes())
        if info['CFBundleIdentifier'] != APP_ID:
            raise ValueError('安装包不属于灵感库。')
        team = expected_team
        for target, bundle_id in [(app, APP_ID), (control, APP_ID + '.Control')]:
            profile = profile_for(target)
            team = team or profile['TeamIdentifier'][0]
            check_profile(profile, bundle_id, team)
            subprocess.run(['/usr/bin/codesign', '--verify', '--strict', '--deep', target],
                           check=True)
            signed = plistlib.loads(subprocess.check_output(
                ['/usr/bin/codesign', '-d', '--xml', '--entitlements', '-', target], stderr=subprocess.PIPE))
            if (signed.get('get-task-allow') or signed.get('com.apple.developer.team-identifier') != team
                    or signed.get('application-identifier') != profile['Entitlements']['application-identifier']):
                raise ValueError('实际签名与分发描述文件不一致。')
        verify_actions(app)
        print('本机分发包检查通过', info['CFBundleShortVersionString'], info['CFBundleVersion'])
        print('尚未提交苹果审核。GitHub 面向用户的下载入口应使用已开放的邀请或商店链接。')


def export_archive(archive, team):
    info = plistlib.loads((archive / 'Info.plist').read_bytes())['ApplicationProperties']
    if info['Team'] != team or info['CFBundleIdentifier'] != APP_ID:
        raise ValueError('归档不属于指定团队的灵感库。')
    bundle = archive / 'Products/Applications/Runner.app'
    for target in (bundle, bundle / 'PlugIns/InspirationControl.appex'):
        # A paid team's development archive can be re-signed by Xcode at export.
        if profile_for(target).get('LocalProvision'):
            raise ValueError('个人测试团队不能分发。请使用开发者计划团队重新归档。')
    verify_actions(bundle)
    dist = ROOT / 'dist/ios'
    dist.mkdir(parents=True, exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix='app-store-', dir=dist))
    options = out / 'ExportOptions.plist'
    options.write_bytes(plistlib.dumps({
        'teamID': team, 'signingStyle': 'automatic', 'method': 'app-store-connect',
        'destination': 'export', 'testFlightInternalTestingOnly': False,
        'manageAppVersionAndBuildNumber': False,
    }))
    xcodebuild = Path(developer_dir(None)) / 'usr/bin/xcodebuild'
    subprocess.run([xcodebuild, '-exportArchive', '-archivePath', archive,
                    '-exportOptionsPlist', options, '-exportPath', out / 'export'], check=True)
    ipa, = (out / 'export').glob('*.ipa')
    check_ipa(ipa, team)
    print('仅供 App Store Connect 上传使用', ipa)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--check', type=Path, help='核验本地 IPA 文件')
    group.add_argument('--archive', type=Path, help='从已签名归档导出 App Store Connect 包')
    parser.add_argument('--team', help='开发者计划团队标识')
    args = parser.parse_args()
    if (args.archive or args.team) and not re.fullmatch('[A-Z0-9]{10}', args.team or ''):
        parser.error('请用 --team 指定十位团队标识。')
    try:
        if args.check:
            check_ipa(args.check, args.team)
        else:
            export_archive(args.archive.resolve(), args.team)
    except (ValueError, OSError, KeyError, IndexError, TypeError, plistlib.InvalidFileException,
            zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        print('分发检查未通过。', exc, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
