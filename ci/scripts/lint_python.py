"""ruff and pylint-odoo on the modules of a repository, with its .ruff.toml and .pylintrc, or the ones of the Odoo
Mates repositories next to this script when it has none.

    lint_python.py all                 every module: any finding fails
    lint_python.py added BASE          the lines added since BASE (e.g. HEAD^1, the target branch of a pull request):
                                       a finding on one of them fails; the rest of the code is cleaned when edited

Environment: REPO_DIR, the repository (the current directory by default); ODOO_VERSION, for pylint-odoo (20.0 by
default).
"""
import os
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
REPO = pathlib.Path(os.environ.get('REPO_DIR') or os.getcwd()).resolve()
VERSION = os.environ.get('ODOO_VERSION') or '20.0'
HUNK = re.compile(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@', re.M)
# file:line:column: code message, as ruff --output-format concise and our pylint template write them
FINDING = re.compile(r'^(?P<path>[^:\s]+):(?P<line>\d+):(?:\d+:)? (?P<message>.+)$')


def config(name, shared):
    own = REPO / name
    return own if own.is_file() else HERE.parent / shared


def modules():
    return sorted(path.parent.name for path in REPO.glob('*/__manifest__.py'))


def added_lines(base):
    """ :return: {path: set of line numbers} of the lines added since `base`, in the modules """
    names = set(modules())
    diff = subprocess.run(['git', 'diff', '--unified=0', '--no-color', '--diff-filter=AMR', base, 'HEAD', '--',
                           '*.py'], cwd=REPO, capture_output=True, text=True, check=True).stdout
    added, path = {}, None
    for line in diff.splitlines():
        if line.startswith('+++ '):
            path = line[6:] if line.startswith('+++ b/') else None
            if path and path.split('/')[0] not in names:
                path = None
        elif path and (match := HUNK.match(line)):
            start, count = int(match[1]), int(match[2] or 1)
            added.setdefault(path, set()).update(range(start, start + count))
    return added


def run(command):
    result = subprocess.run(command, cwd=REPO, capture_output=True, text=True)
    findings = [match for line in result.stdout.splitlines() if (match := FINDING.match(line.strip()))]
    # anything but findings (a crash, a usage error) fails, findings or not
    if result.returncode and not findings:
        print(result.stdout[-3000:], result.stderr[-3000:], sep='\n')
        sys.exit(f'{command[0]} failed (exit {result.returncode})')
    return findings


def ruff(paths):
    return run(['ruff', 'check', '--config', str(config('.ruff.toml', 'ruff.toml')), '--output-format', 'concise',
                '--force-exclude', *paths])


def pylint(paths):
    rcfile = config('.pylintrc', 'pylintrc')
    # the odooapps repository numbers its modules 1.3.9, not 20.0.1.3.9: a repository wanting the long numbers
    # checked says so in its own .pylintrc
    disable = 'manifest-behind-migrations'
    if rcfile.parent != REPO:
        disable += ',manifest-version-format'
    return run([sys.executable, '-m', 'pylint', f'--rcfile={rcfile}', f'--valid-odoo-versions={VERSION}',
                f'--disable={disable}', '--score=n',
                '--msg-template={path}:{line}:{column}: {msg_id} {symbol}: {msg}', *paths])


def main():
    scope = sys.argv[1] if len(sys.argv) > 1 else 'all'
    names = modules()
    if not names:
        print('No module: nothing to lint')
        return 0
    if scope == 'all':
        findings = ruff(['.']) + pylint(names)
    else:
        added = added_lines(sys.argv[2])
        if not added:
            print('No Python line added: nothing to lint')
            return 0
        edited = sorted({path.split('/')[0] for path in added})
        print('Lines added in:', *sorted(added), sep='\n  ')
        findings = [finding for finding in ruff(sorted(added)) + pylint(edited)
                    if int(finding['line']) in added.get(finding['path'], ())]
    for finding in findings:
        print(f'::error file={finding["path"]},line={finding["line"]}::{finding["message"]}')
    if findings:
        print(f'{len(findings)} finding(s): fix them, or see the rules in {config(".ruff.toml", "ruff.toml").name} '
              f'and {config(".pylintrc", "pylintrc").name}.')
        return 1
    print('ruff and pylint-odoo: all fine.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
