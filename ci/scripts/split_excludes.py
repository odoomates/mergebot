#!/usr/bin/env python3
"""Split the modules to install between the shared test database and databases of their own.

A module whose manifest excludes another module of the list cannot be installed with it, e.g. two backend
themes: it is tested on a database of its own, with the modules of the repository that depend on it.

    split_excludes.py <repository> <modules, comma separated>

Prints the modules of the shared database on the first line, then one line per database of its own.
"""
import ast
import sys
from pathlib import Path


def manifest(repo, name):
    path = Path(repo, name, '__manifest__.py')
    return ast.literal_eval(path.read_text()) if path.is_file() else {}


def main(repo, modules):
    modules = [name for name in modules.split(',') if name]
    manifests = {name: manifest(repo, name) for name in modules}
    alone = [name for name in modules
             if any(other in modules and other != name for other in manifests[name].get('excludes', []))]

    def depends_on(name, target, seen=()):
        depends = manifests.get(name, {}).get('depends', [])
        return target in depends or any(
            depend not in seen and depends_on(depend, target, (*seen, name)) for depend in depends)

    groups = [[name] + [other for other in modules if other != name and depends_on(other, name)]
              for name in alone]
    apart = {name for group in groups for name in group}
    print(','.join(name for name in modules if name not in apart))
    for group in groups:
        print(','.join(group))


if __name__ == '__main__':
    main(*sys.argv[1:3])
