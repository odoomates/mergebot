# Mergebot

The mergebot of the Odoo Mates repositories of Odoo modules: it merges pull requests on a comment, bumps the
version of the modules they change, thanks their authors and forward-ports them to the higher version branches.
It lives here once, and each repository calls it.

## Use it in a repository

`.github/workflows/mergebot.yml` of the repository:

```yaml
name: Mergebot

on:
  issue_comment:
    types: [created]
  pull_request_target:
    types: [opened, closed]

permissions: {}

jobs:
  mergebot:
    permissions:
      contents: write
      pull-requests: write
      issues: write
      checks: read
    uses: odoomates/mergebot/.github/workflows/mergebot.yml@main
    secrets: inherit
```

Secrets of the repository:

- `MERGEBOT_TOKEN`: a token of an admin of the repository, to rebase, bump and open the forward-ports. Without it
  the bot only merges.
- `MERGEBOT_LINKED_REPOS` (optional): the other repositories whose pull requests may be linked to this one,
  `owner/repo` separated by spaces.
- `MERGEBOT_MIGRATION_CHECK` (optional): `owner/repo@ref` of a migration checker run on the forward-ports.

With `opened` in `pull_request_target`, a new pull request from a fork with *Allow edits by maintainers* off gets
one comment asking to tick it: the rebases before a merge push to the branch of the pull request, which needs it.
When a rebase fails for that reason, the bot says so instead of guessing a conflict.

Inputs: `bot-ref`, the branch of the scripts (`main` by default: set it with `uses:` to try another branch), and
`roles`, the roles allowed to command the bot (`admin maintain write` by default).

## CI: the same checks in every repository

`.github/workflows/ci.yml` here holds the checks of a pull request; each repository calls it and says only what is
its own. The checks, by the name GitHub shows (`ci / ...`):

| Check | What it does |
|---|---|
| `lint` | ruff and pylint-odoo: every module (`lint-scope: all`), or the lines a pull request or a merge adds (`added`) |
| `tests`, or one per entry of `tests` | installs the modules and runs their tests |
| `upgrade` | installs the version before the change, upgrades to it: no error, no warning (with `upgrade-modules`) |
| `commit messages` | `[TAG] module: summary`, the summary at most 50 characters |
| `security` | SQL injection and XSS patterns, files that must not be committed, in the lines added |
| `odoo guidelines` | the Odoo guidelines, in the lines added |
| `store check` | the modules touched are ready for the Odoo Apps store: license, icon, page, banner, ASCII |
| `version check` | code of another version of Odoo, in the lines added (needs `MERGEBOT_MIGRATION_CHECK`) |
| `odoo lint` | the linter of this version of Odoo, on the files edited |

`.github/workflows/ci.yml` of the repository:

```yaml
name: CI

on:
  push:
    branches: ['20.0']
  pull_request:
    branches: ['20.0']
  workflow_dispatch:

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

permissions:
  contents: read
  pull-requests: read

jobs:
  ci:
    uses: odoomates/mergebot/.github/workflows/ci.yml@main
    secrets: inherit
    with:
      # all optional
      extra-addons-repo: odoomates/odooapps   # the modules depend on modules of another repository
      extra-addons: |                         # only these of them (all of them when empty)
        om_approval
      tests: '[{"name": "tests", "modules": "*"}]'   # * is every module of the repository
      upgrade-modules: my_bundle              # installed before the change, upgraded to it
      lint-scope: all                         # all, or added (the default): the lines a pull request or a merge adds
```

ruff and pylint-odoo read the `.ruff.toml` and `.pylintrc` of the repository, else `ci/ruff.toml` and
`ci/pylintrc` here. Inputs `odoo-version` and `python-version` (20.0 and 3.13 by default) serve the older branches.

`.github/workflows/weekly.yml` here installs each module alone and upgrades the last release tagged; a repository
calls it from a scheduled workflow with the same `extra-addons-*` inputs, `exclude` (the modules not installed alone,
e.g. a bundle) and `upgrade-modules`.

On a branch with required checks, the names are `ci / lint`, `ci / tests (...)` and so on. The mergebot waits for
every check of a pull request, whatever its name.

## Previews of pull requests

`.github/workflows/preview.yml` here runs a pull request in a GitHub Codespace (the devcontainer of the repository)
and gives its Odoo at a public URL, on the codespaces of the owner of a token: `/preview` on a pull request, by a
maintainer (again: restarts it, rebuilt after new commits), `/preview stop` deletes it. A pull request of a member
gets its preview by itself; the others get a link to open it in their own codespace. A preview stops after 30 minutes
unused and is deleted when the pull request is closed, or after a week; at most `max-previews` (2) are kept.

`.github/workflows/preview.yml` of the repository:

```yaml
name: preview
on:
  issue_comment:
    types: [created]
  pull_request_target:
    types: [opened, closed]
  schedule:
    - cron: '0 3 * * *'
permissions:
  contents: read
  issues: write
  pull-requests: write
jobs:
  preview:
    uses: odoomates/mergebot/.github/workflows/preview.yml@main
    secrets: inherit
```

Secret: `PREVIEW_TOKEN`, a token with the `codespace` scope of the account whose codespaces (and free hours) run the
previews. A preview runs the code of the pull request: a maintainer reads it before `/preview`.

## Commands

On the first line of a comment of a pull request, by a maintainer:

- `/mergebot r+` merges it once CI is green, then raises the patch version of the modules it changes; a branch
  behind its target branch is rebased first, and CI runs again before the merge;
- `/mergebot r+ minor` (or `major`) does the same with a minor or major version;
- `/mergebot r+ nobump` does the same without raising the version;
- `/mergebot r+ skipci` merges it now, without waiting for CI: only for an admin;
- `/mergebot r+ fw+` merges it, then forward-ports it: one pull request of its commits to every higher version
  branch, a draft where they do not apply; `/mergebot r+ fw+ 19.0` (or `fw+ upto 19.0`) stops at that branch;
- `/mergebot rebase` rebases the branch on its target branch;
- `/mergebot squash` makes the commits one commit, with the message of the first one;
- `/mergebot r-` cancels a merge waiting for CI, or for a linked pull request.

A line `Linked: owner/repo#12` in the description links two pull requests: `/mergebot r+` on one waits for
`/mergebot r+` on the other, and the second merges both.

The bot never checks out nor runs the code of a pull request: it runs its own scripts, from this repository, and
calls the GitHub API.

## Changes

The repositories call `main`: a change merged there applies to all of them at once. So a change comes as a pull
request whose checks pass, and is tried first on a test repository calling its branch, with `uses:` and `bot-ref`
set to it.
