"""Build the Windows x64 installer, portable ZIP and matching update metadata."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
EXE = 'NewClass-Setup-x64.exe'
ZIP = 'NewClass-Windows-x64.zip'
MANIFEST = 'windows.json'
PORTABLE = '.newclass-portable'
RUNTIME = ('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')


def check(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def runtime():
    finder = Path(os.environ['ProgramFiles(x86)']) / 'Microsoft Visual Studio/Installer/vswhere.exe'
    result = subprocess.check_output([str(finder), '-latest', '-products', '*', '-requires',
                                      'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
                                      '-property', 'installationPath', '-utf8']).decode('utf-8-sig').strip()
    check(result, 'MSVC Build Tools not found')
    folders = (Path(result) / 'VC/Redist/MSVC').glob('*/x64/Microsoft.VC*.CRT')
    return max((p for p in folders if all((p / n).is_file() for n in RUNTIME)),
               key=lambda p: tuple(map(int, p.parents[1].name.split('.'))))


def portable_manifest(hashes):
    # Hash the entire record list as well, so removing a complete line is detectable.
    body = ''.join(f'{value}\t{name}\n' for name, value in sorted(hashes.items())).encode('utf-8')
    checksum = hashlib.sha256(body).hexdigest().upper()
    return f'NewClass-Portable-v1\t{checksum}\n'.encode('ascii') + body


def write_payload(destination, files):
    hashes = {}
    with zipfile.ZipFile(destination, 'x', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name, path in sorted(files.items()):
            contents = path.read_bytes()
            archive.writestr(name, contents)
            hashes[name] = hashlib.sha256(contents).hexdigest().upper()
        archive.writestr(PORTABLE, portable_manifest(hashes))
    with zipfile.ZipFile(destination) as archive:
        check(archive.testzip() is None and len(archive.namelist()) == len(files) + 1, 'Bad ZIP')


def package(target, version, code, notes):
    check(re.fullmatch(r'\d+\.\d+\.\d+', version) and 0 < code < 65535, 'Invalid Windows version')
    build = ROOT / 'build/windows/x64/runner/Release'
    check(build.is_dir(), 'Build the Windows application first')
    files = {f.relative_to(build).as_posix(): f for f in build.rglob('*') if f.is_file()}
    needed = {'newclass.exe', 'flutter_windows.dll', 'flutter_secure_storage_windows_plugin.dll',
              'onnxruntime.dll', 'data/captcha/ddddocr.onnx', 'data/captcha/charset.txt',
              'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/assets/desktop_icon.png',
              'data/flutter_assets/assets/campus_map.webp', 'data/flutter_assets/shaders/liquid_glass.frag'}
    check(needed <= files.keys(), 'Incomplete Flutter release')
    allowed = {'newclass.exe', 'flutter_windows.dll', 'flutter_secure_storage_windows_plugin.dll',
               'onnxruntime.dll', 'dartjni.dll', 'native_assets.json', *RUNTIME}
    for name, path in files.items():
        check(not path.is_symlink() and path.resolve().is_relative_to(build.resolve()), 'Unexpected link')
        check(name in allowed or name in ('data/app.so', 'data/icudtl.dat',
              'data/captcha/ddddocr.onnx', 'data/captcha/charset.txt') or
              (name.startswith('data/flutter_assets/') and path.suffix.lower() in
               ('.json', '.bin', '.frag', '.ttf', '.otf', '.webp', '.png', '.z')), f'Unexpected file {name}')
    app = files['newclass.exe'].read_bytes()
    pe = struct.unpack_from('<I', app, 60)[0]
    check(app[pe:pe + 6] == b'PE\x00\x00\x64\x86', 'Expected x64 PE')
    check(f'{version}+{code}'.encode('utf-16le') in app, 'Version differs from the built application')
    redist = runtime()
    files.update({n: redist / n for n in RUNTIME})
    target.mkdir(parents=True, exist_ok=True)
    check(not any(target.iterdir()), 'Use a fresh output directory')
    write_payload(target / ZIP, files)
    subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-File', str(HERE / 'build-installer.ps1'),
                    '-Payload', str(target / ZIP), '-Output', str(target / EXE),
                    '-Icon', str(ROOT / 'windows/runner/resources/app_icon.ico'), '-Version', f'{version}.{code}'], check=True)
    for arg in ['--verify', '--test-rollback']:
        subprocess.run([str(target / EXE), arg], check=True, timeout=90)
    assets = [{'name': n, 'sha256': digest(target / n), 'size': (target / n).stat().st_size} for n in [EXE, ZIP]]
    data = {'versionName': version, 'versionCode': code, 'notes': notes.strip(),
            'publishedAt': dt.datetime.now(dt.timezone.utc).isoformat(timespec='seconds'),
            'sha256': assets[0]['sha256'], 'size': assets[0]['size'], 'assets': assets}
    (target / MANIFEST).write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    (target / 'SHA256SUMS.txt').write_text(''.join(f'{digest(target / n)}  {n}\n' for n in (EXE, ZIP, MANIFEST)), encoding='ascii')
    print(version, code, assets)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('output', type=Path)
    parser.add_argument('--build-number', required=True, type=int)
    args = parser.parse_args()
    version = re.search(r'^version: (\d+\.\d+\.\d+)\+', (ROOT / 'pubspec.yaml').read_text('utf-8'), re.M)[1]
    package(args.output.resolve(), version, args.build_number, (HERE / 'release-notes.txt').read_text('utf-8'))
