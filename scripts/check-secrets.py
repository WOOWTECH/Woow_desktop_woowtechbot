#!/usr/bin/env python3
"""Offline check that no credential is committed: private keys, cloud and GitHub tokens, API keys, passwords in URLs.

Scans every tracked (and not ignored) text file, and with --history every blob in the Git history. Findings are printed
as path:line:rule without the matched text. Lines added by the upstream patches that carry deliberately fake test
values are recognised by the placeholder words around them (see FAKE); anything else must be removed, not allow-listed.

Exit 0: clean; exit 1: findings; exit 2: input error.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = {
    'private-key': re.compile(r'-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED |PGP )?PRIVATE KEY(?: BLOCK)?-----'),
    'github-token': re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})\b'),
    'aws-access-key': re.compile(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b'),
    'slack-token': re.compile(r'\bxox[abposr]-[A-Za-z0-9-]{10,}\b'),
    'openai-anthropic-key': re.compile(r'\bsk-(?:ant-|proj-)?[A-Za-z0-9_-]{32,}\b'),
    'google-api-key': re.compile(r'\bAIza[0-9A-Za-z_-]{35}\b'),
    'stripe-key': re.compile(r'\b(?:sk|rk)_live_[0-9A-Za-z]{20,}\b'),
    'posthog-key': re.compile(r'\bphc_[A-Za-z0-9]{30,}\b'),
    'apple-p8-or-p12': re.compile(r'\bMII[A-Za-z0-9+/]{60,}'),
    'password-in-url': re.compile(r'\b[a-z][a-z0-9+.-]*://[^/\s:@"\']+:[^/\s@"\']{6,}@[A-Za-z0-9.-]+'),
    'cloudflare-tunnel-token': re.compile(r'\beyJhIjoi[A-Za-z0-9_-]{40,}'),
}
# Words that mark a value as a made-up test fixture (upstream's own tests use these around fake keys).
FAKE = re.compile(r'fake|example|dummy|placeholder|test|redact|xxxx|not-a-real|sample|invalid|<[a-z_-]+>', re.I)


def listed_files(root):
    out = subprocess.run(['git', '-C', str(root), 'ls-files', '-z', '--cached', '--others', '--exclude-standard'],
                         capture_output=True, check=True).stdout
    return sorted({p for p in out.decode('utf-8', 'surrogateescape').split('\0') if p})


def is_text(data):
    return b'\0' not in data[:8192]


def binary_hunk_free(text):
    lines, inside = text.split('\n'), False
    for i, line in enumerate(lines):
        if line == 'GIT binary patch':
            inside = True
        elif inside and line == '' and i + 1 < len(lines) and not lines[i + 1].startswith(('literal ', 'delta ')):
            inside = False
        elif inside:
            lines[i] = ''
    return '\n'.join(lines)


def scan_text(name, text):
    # A history blob is named `path@sha`: its kind is the path's.
    patch = name.split('@', 1)[0].endswith('.patch')
    if patch:
        text = binary_hunk_free(text)
    found = []
    for number, line in enumerate(text.splitlines(), 1):
        for rule, pattern in RULES.items():
            for match in pattern.finditer(line):
                if rule in ('openai-anthropic-key', 'password-in-url', 'apple-p8-or-p12') and FAKE.search(line):
                    continue
                # 0040 deletes upstream's public, write-only analytics project key from the app: a removed line of
                # upstream's published source, not a credential of ours.
                if rule == 'posthog-key' and patch and line.startswith('-'):
                    continue
                if rule == 'password-in-url' and re.search(r'://[^:]+:\$\{|://[^:]+:\$[A-Z_]|://user:pass@|:password@', line):
                    continue
                found.append((name, number, rule))
    return found


def scan_tree(root):
    findings, scanned = [], 0
    for rel in listed_files(root):
        path = root / rel
        if path.is_symlink() or not path.is_file():
            continue
        data = path.read_bytes()
        if not is_text(data):
            continue
        scanned += 1
        findings += scan_text(rel, data.decode('utf-8', 'replace'))
    return findings, scanned


def scan_history(root):
    revs = subprocess.run(['git', '-C', str(root), 'rev-list', '--objects', '--all'], capture_output=True, check=True, text=True).stdout
    findings, scanned, seen = [], 0, set()
    for line in revs.splitlines():
        parts = line.split(' ', 1)
        if len(parts) != 2 or parts[0] in seen:
            continue
        seen.add(parts[0])
        kind = subprocess.run(['git', '-C', str(root), 'cat-file', '-t', parts[0]], capture_output=True, text=True).stdout.strip()
        if kind != 'blob':
            continue
        data = subprocess.run(['git', '-C', str(root), 'cat-file', 'blob', parts[0]], capture_output=True).stdout
        if not is_text(data):
            continue
        scanned += 1
        findings += scan_text(f'{parts[1]}@{parts[0][:12]}', data.decode('utf-8', 'replace'))
    msgs = subprocess.run(['git', '-C', str(root), 'log', '--all', '--format=%H%n%B'], capture_output=True, text=True).stdout
    findings += scan_text('commit-messages', msgs)
    return findings, scanned


def self_test():
    k = 'gh' + 'p_' + 'A' * 36
    assert scan_text('a.txt', f'token = "{k}"\n') == [('a.txt', 1, 'github-token')]
    assert scan_text('a.txt', '-----BEGIN ' + 'PRIVATE KEY-----\n') == [('a.txt', 1, 'private-key')]
    assert scan_text('a.txt', 'apiKey: "sk-' + 'b' * 40 + '"  // fake key for the test\n') == []
    assert scan_text('a.txt', 'url = https://user:' + 'hunter22secret' + '@db.internal\n') == [('a.txt', 1, 'password-in-url')]
    assert scan_text('a.txt', 'https://github.com/org/repo and ghcr.io/org/image:1.2\n') == []
    binary = 'GIT binary patch\nliteral 9\nz' + 'gh' + 'p_' + 'A' * 36 + '\n\ndiff --git a/x b/x\n'
    assert scan_text('x.patch@0123456789ab', binary) == []
    print('secrets self-test passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--history', action='store_true', help='also scan every blob and commit message in the Git history')
    args = parser.parse_args()
    self_test()
    root = args.root.resolve()
    if not (root / '.git').exists():
        print('input error: --root must be a Git checkout', file=sys.stderr)
        return 2
    findings, scanned = scan_tree(root)
    if args.history:
        more, blobs = scan_history(root)
        findings += more
        scanned += blobs
    for name, number, rule in findings:
        print(f'{name}:{number}: {rule} (matched text not shown)', file=sys.stderr)
    if findings:
        print(f'secrets check FAILED: {len(findings)} finding(s) in {scanned} files/blobs', file=sys.stderr)
        return 1
    print(f'secrets check passed: {scanned} files/blobs')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
