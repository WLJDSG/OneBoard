#!/usr/bin/env python3
"""Bundle the exact local project sources and locked build recipes with the GPL release."""
from pathlib import Path
import hashlib
import json
import subprocess
import tarfile

root = Path(__file__).resolve().parent.parent
output = root / 'build/OneBoard-Source.tar.gz'
if (root / 'SOURCE-SHA256.json').is_file() and not (root / '.git').exists():
    # An extracted release can be rebuilt and packaged without a Git checkout.
    paths = list(json.loads((root / 'SOURCE-SHA256.json').read_text()))
else:
    paths = subprocess.check_output([
        'git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--',
        'OneBoard', 'Vendor', 'ProxySidecar', 'script', 'ThirdPartyNotices', 'LICENSE', 'README.md', 'docs'
    ], cwd=root).decode().split('\0')
files = sorted({p for p in paths if p and (root / p).is_file()})
manifest = {p: hashlib.sha256((root / p).read_bytes()).hexdigest() for p in files}
output.parent.mkdir(parents=True, exist_ok=True)
with tarfile.open(output, 'w:gz') as archive:
    for path in files:
        archive.add(root / path, arcname='OneBoard-Source/' + path, recursive=False)
    import io
    data = (json.dumps(manifest, indent=2, ensure_ascii=False) + '\n').encode()
    info = tarfile.TarInfo('OneBoard-Source/SOURCE-SHA256.json')
    info.size = len(data)
    archive.addfile(info, io.BytesIO(data))
print(f'Bundled {len(files)} project source files: {output}')
