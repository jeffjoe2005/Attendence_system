"""Package an existing Windows Release build with app-local MSVC runtimes.

Run after flutter build windows --release. Includes no backend or user data.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import zipfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--destination', type=Path, required=True)
    args = parser.parse_args()
    project = Path(__file__).resolve().parents[1]
    source = project / 'build/windows/x64/runner/Release'
    for name in ['attendance_system.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets']:
        if not (source / name).exists():
            raise SystemExit('Missing release artifact: ' + name)
    vswhere = Path('C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe')
    installation = Path(subprocess.check_output([str(vswhere), '-latest', '-products', '*', '-property', 'installationPath'], text=True).strip())
    version = lambda p: tuple(int(x) for x in p.name.split('.'))
    redist = max([p for p in (installation / 'VC/Redist/MSVC').iterdir() if re.fullmatch(r'[\d.]+', p.name)], key=version)
    runtime = redist / 'x64/Microsoft.VC143.CRT'
    toolchain = max((installation / 'VC/Tools/MSVC').iterdir(), key=version)
    dumpbin = toolchain / 'bin/Hostx64/x64/dumpbin.exe'
    destination = args.destination.resolve()
    if destination.exists():
        raise SystemExit('Choose a new destination; existing packages are never removed or overwritten')
    destination.mkdir(parents=True)
    for path in source.iterdir():
        if path.is_dir():
            shutil.copytree(path, destination / path.name)
        elif path.suffix.lower() in {'.exe', '.dll', '.json'}:
            shutil.copy2(path, destination / path.name)
    for path in runtime.glob('*.dll'):
        shutil.copy2(path, destination / path.name)

    imports = {}
    binaries = [p for p in destination.rglob('*') if p.suffix.lower() in {'.exe', '.dll', '.so'}]
    system = Path('C:/Windows/System32')
    bundled = {p.name.lower() for p in destination.glob('*.dll')}
    missing = []
    for binary in binaries:
        output = subprocess.check_output([str(dumpbin), '/DEPENDENTS', str(binary)], text=True, errors='replace')
        dependencies = sorted(set(re.findall(r'^\s+([\w.-]+\.dll)\s*$', output, flags=re.M | re.I)))
        imports[str(binary.relative_to(destination))] = dependencies
        for name in dependencies:
            lower = name.lower()
            if lower.endswith(('140d.dll', '140_1d.dll')) or lower == 'ucrtbased.dll':
                missing.append('Debug runtime is not portable: ' + name)
            if re.match(r'(?:msvcp|vcruntime|concrt|vccorlib)\d+', lower) and lower not in bundled:
                missing.append('Missing app-local runtime: ' + name)
            elif lower not in bundled and not lower.startswith(('api-ms-', 'ext-ms-')) and not (system / name).exists():
                missing.append('Missing dependency: ' + name)
    if missing:
        raise SystemExit('\n'.join(sorted(set(missing))))

    (destination / 'START_ATTENDANCE.bat').write_text(
        '@echo off\r\ncd /d "%~dp0"\r\nstart "" "%~dp0attendance_system.exe"\r\n', encoding='ascii')
    (destination / 'READ_ME_FIRST.txt').write_text('''NIT Goa Attendance - portable Windows x64 release

1. Copy this entire folder to the other laptop, or extract the entire ZIP there.
2. Double-click attendance_system.exe (or START_ATTENDANCE.bat).
3. Choose Sign in with Google. Complete sign-in in the default browser, then
   return to the app. Use your permitted college Google account.

Requires 64-bit Windows 10/11, internet access, and a working default web browser.
No Flutter SDK, Visual Studio, Python, Java, database installation, USB connection,
or connection to the developer's PC is needed. Do not move the EXE alone or run it
inside the ZIP: keep all DLLs and the data folder together.

This package uses the existing shared AWS application at https://65.2.8.114.
It contains no account login sessions, database passwords, SSH keys, local
attendance databases or backend server. Your login and access permissions are
checked by the cloud API; course and attendance records remain in shared RDS.

Packaging does not empty the shared database. The requested empty-start reset
and automatic admission-year/semester allocation changes are not included yet.

The application-local Microsoft C++ runtime DLLs are included alongside the EXE.
If files are missing after transfer, extract a fresh complete copy of the ZIP.
The package has been dependency-checked and startup-tested on the build computer;
it has not been tested on your friend's specific laptop.
''', encoding='utf-8')
    (destination / 'DEPENDENCIES.json').write_text(json.dumps({
        'architecture': 'Windows x64', 'build': 'Release', 'runtime_version': redist.name,
        'imports': imports,
        'reference': 'https://docs.flutter.dev/platform-integration/windows/building',
        'runtime_reference': 'https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files',
    }, indent=2), encoding='utf-8')
    hashes = {p.relative_to(destination).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in sorted(destination.rglob('*')) if p.is_file()}
    (destination / 'SHA256SUMS.txt').write_text(''.join(f'{digest}  {name}\n' for name, digest in hashes.items()), encoding='utf-8')
    archive = destination.with_suffix('.zip')
    if archive.exists():
        raise SystemExit('Archive already exists; choose a fresh destination')
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as output:
        for path in sorted(destination.rglob('*')):
            if path.is_file(): output.write(path, destination.name + '/' + path.relative_to(destination).as_posix())
    with zipfile.ZipFile(archive) as check:
        if check.testzip() is not None: raise SystemExit('ZIP integrity verification failed')
    print(json.dumps({'folder': str(destination), 'zip': str(archive), 'files': len(hashes) + 1,
        'zip_mb': round(archive.stat().st_size / 1024**2, 1), 'sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
        'checked_binaries': len(binaries), 'missing_dependencies': missing}, indent=2))


if __name__ == '__main__':
    main()
