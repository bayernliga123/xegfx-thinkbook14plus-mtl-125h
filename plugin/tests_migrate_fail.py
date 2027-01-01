#!/usr/bin/env python3
"""Migrate must not destroy the new image when the GPU wait fails."""
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
vk = (here / 'nvmtl_vk.c').read_text()
start = vk.index('int nvmtl_vk_image_migrate(')
stop = vk.index('\nint nvmtl_vk_buffer_migrate(', start)
live = vk[start:stop] + '\n'

with tempfile.TemporaryDirectory(dir=here) as tmp:
    work = Path(tmp)
    (work / 'live.h').write_text(live)
    exe = work / 'migrate'
    subprocess.run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-unused-variable', '-Wno-unused-function',
                    '-I', work, '-I', here, here / 'tests_migrate_fail.m', '-framework', 'Foundation', '-o', exe],
                   check=True, timeout=20)
    run = subprocess.run([exe], text=True, capture_output=True, timeout=10)
    print(run.stdout, end='')
    if run.stderr:
        print(run.stderr, end='')
    raise SystemExit(run.returncode)
