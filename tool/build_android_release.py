"""Build and verify a signed universal or ARM64 Android APK."""
import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--arm64', action='store_true', help='Build the smaller ARM64 phone edition')
args = parser.parse_args()
platforms = 'android-arm64' if args.arm64 else 'android-arm,android-arm64,android-x64'
flutter = os.environ.get('FLUTTER_BIN') or shutil.which('flutter')
if not flutter:
    raise SystemExit('Put Flutter on PATH or set FLUTTER_BIN.')
subprocess.run([sys.executable, str(root / 'tool/prepare_android_javascript.py')], cwd=root, check=True)
subprocess.run([flutter, 'build', 'apk', '--release', '--config-only', '--no-pub',
                '--target-platform', platforms], cwd=root, check=True)
# Keep Flutter's Windows paths semantically unchanged while satisfying Android
# lint's property-file escaping check (the drive colon must be escaped too).
properties = root / 'android/local.properties'
source = properties.read_text(encoding='utf-8')
source = re.sub(r'^((?:sdk\.dir|flutter\.sdk)=)([A-Za-z]):',
    lambda match: match[1] + match[2] + r'\:', source, flags=re.M)
properties.write_text(source, encoding='utf-8')
wrapper = root / 'android/gradlew.bat'
subprocess.run([str(wrapper), ':app:assembleRelease',
    '-Ptarget-platform=' + platforms, '-Ptarget=lib/main.dart',
    '-Pdart-obfuscation=false', '-Ptrack-widget-creation=false', '-Ptree-shake-icons=true'],
    cwd=root / 'android', check=True)
apk = root / 'build/app/outputs/apk/release/app-release.apk'
destination = root / 'build/deliveries' / (
    'Nazzelha-Android-arm64-v8a.apk' if args.arm64 else 'Nazzelha-Android.apk')
destination.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(apk, destination)
print(destination.name, destination.stat().st_size, 'bytes')
version = re.search(r'^version:\s*(\S+)', (root / 'pubspec.yaml').read_text(), re.M)[1]
name, code = version.split('+')
subprocess.run([sys.executable, str(root / 'tool/verify_android_release.py'), str(destination),
    '--expected-version', name, '--expected-version-code', code,
    *(['--abi', 'arm64-v8a'] if args.arm64 else [])], cwd=root, check=True)
