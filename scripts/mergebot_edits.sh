#!/usr/bin/env bash
# On a new pull request from a fork, ask once for "Allow edits by maintainers": with it off, nobody but the author
# can push to the branch, so the mergebot cannot rebase it before the merge. A fork of an organization cannot allow
# it at all: the note then asks the author to keep the branch rebased.
# Environment: GH_TOKEN, REPO, PR.
set -euo pipefail

marker='<!-- mergebot-edits -->'
read -r head_repo can_modify owner_type author is_bot < <(gh api "repos/$REPO/pulls/$PR" \
    --jq '[.head.repo.full_name // "", .maintainer_can_modify, .head.repo.owner.type // "", .user.login,
           (.user.type == "Bot")] | map(tostring) | join(" ")')
[ "$head_repo" != "$REPO" ] && [ -n "$head_repo" ] || exit 0
[ "$can_modify" = false ] || exit 0
[ "$is_bot" = true ] && exit 0
if gh api "repos/$REPO/issues/$PR/comments" --paginate --jq '.[].body' | grep -qF "$marker"; then
    exit 0
fi

if [ "$owner_type" = Organization ]; then
    body="Thank you @$author! This pull request comes from a fork owned by an organization, where GitHub does not let maintainers push to the branch. Before the merge we rebase pull requests on the latest commit of their target branch: when we ask, please rebase this branch and force-push. Thanks!"
else
    body="Thank you @$author! Could you tick **Allow edits by maintainers** in the right column of this pull request? Before the merge we rebase pull requests on the latest commit of their target branch, and with this box off we cannot do it for you. Your commits keep your name. Thanks!"
fi
gh pr comment "$PR" --repo "$REPO" --body "$body

$marker" > /dev/null
