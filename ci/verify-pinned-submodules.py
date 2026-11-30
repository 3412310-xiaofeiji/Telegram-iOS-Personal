#!/usr/bin/env python3
"""Fail closed on every recursive gitlink, not status output or clone directories."""
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]

def git(root, *args):
    return subprocess.check_output(['git', '-C', str(root), *args])

def verify(root, prefix=''):
    entries = git(root, 'ls-tree', '-rz', 'HEAD').split(b'\0')
    links = {}
    for entry in filter(None, entries):
        info, path = entry.split(b'\t', 1)
        mode, kind, sha = info.split()
        if mode == b'160000':
            links[os.fsdecode(path)] = sha.decode()
    modules = root / '.gitmodules'
    configured = set()
    if modules.is_file():
        result = subprocess.run(['git', 'config', '-f', str(modules), '--get-regexp', r'^submodule\..*\.path$'], stdout=subprocess.PIPE, check=False)
        assert result.returncode in (0, 1), f'Cannot parse {modules}'
        configured = {line.split(None, 1)[1] for line in result.stdout.decode().splitlines()}
    assert configured == set(links), f'{prefix}: .gitmodules / gitlink mismatch'
    count = 0
    for path, pin in sorted(links.items()):
        checkout = root / path
        label = prefix + path
        # rev-parse alone in an empty directory would silently return the parent HEAD.
        assert (checkout / '.git').exists(), f'{label}: uninitialized checkout'
        assert git(checkout, 'rev-parse', 'HEAD').decode().strip() == pin, f'{label}: wrong pin'
        tracked = git(checkout, 'ls-files', '-z').split(b'\0')
        assert any(tracked), f'{label}: empty tracked index'
        missing = git(checkout, 'ls-files', '--deleted', '-z')
        assert not missing, f'{label}: tracked source missing: {missing[:200]!r}'
        subprocess.run(['git', '-C', str(checkout), 'diff', '--quiet', 'HEAD', '--'], check=True)
        print(f'PIN OK {label} {pin}', flush=True)
        count += 1 + verify(checkout, label + '/')
    return count

if __name__ == '__main__':
    try:
        count = verify(ROOT)
        rust = list((ROOT / 'submodules/tlottie/tlottie/src').rglob('*.rs'))
        assert rust and all(p.is_file() and p.stat().st_size > 0 for p in rust), 'Required tlottie Rust sources absent or empty'
        print(f'DEPENDENCY GATE PASS: {count} recursive pinned checkouts; {len(rust)} nonempty tlottie Rust files', flush=True)
    except (AssertionError, subprocess.CalledProcessError) as error:
        sys.exit(f'STOP: incomplete or modified pinned dependencies: {error}')
