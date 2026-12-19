#!/usr/bin/env bash
# Previews of pull requests in GitHub Codespaces: see .github/workflows/preview.yml.
# Environment: GH_TOKEN (comments), PREVIEW_TOKEN (codespaces), REPO, EVENT, ACTION, PR, BODY, ACTOR,
# AUTHOR_ASSOCIATION, MAX_PREVIEWS.
set -euo pipefail
max=${MAX_PREVIEWS:-2}
port=8069
say() { gh pr comment "$PR" --repo "$REPO" --body "$1" > /dev/null; }
cs() { GH_TOKEN=$PREVIEW_TOKEN gh "$@"; }
own_link="https://codespaces.new/$REPO/pull/$PR?quickstart=1"

# the codespaces of the previews of this repository, as "name display_name state last_used_at"
previews() {
    cs api user/codespaces --paginate --jq ".codespaces[] | select(.repository.full_name == \"$REPO\")
        | select(.display_name | test(\"^pr-[0-9]+-\")) | \"\(.name) \(.display_name) \(.state) \(.last_used_at)\""
}
delete() { cs api -X DELETE "user/codespaces/$1" > /dev/null 2>&1 || true; }
# the previews of pull request $1
of_pr() { previews | awk -v p="pr-$1-" 'index($2, p) == 1'; }

if [ "$EVENT" = schedule ] || [ "$EVENT" = workflow_dispatch ]; then
    [ -n "${PREVIEW_TOKEN:-}" ] || exit 0
    # the previews of closed pull requests, and those unused for a week
    week_ago=$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ)
    previews | while read -r name display state used; do
        number=${display#pr-}; number=${number%%-*}
        pr_state=$(gh pr view "$number" --repo "$REPO" --json state --jq .state 2>/dev/null || echo CLOSED)
        if [ "$pr_state" != OPEN ] || [[ $used < $week_ago ]]; then
            echo "Deleting $display ($state, last used $used, pull request $pr_state)"
            delete "$name"
        fi
    done
    exit 0
fi

if [ "$EVENT" = pull_request_target ] && [ "$ACTION" = closed ]; then
    [ -n "${PREVIEW_TOKEN:-}" ] || exit 0
    of_pr "$PR" | while read -r name _; do delete "$name"; done
    exit 0
fi

command=start
if [ "$EVENT" = issue_comment ]; then
    first=$(printf '%s\n' "$BODY" | tr -d '\r' | grep -v '^[[:space:]]*$' | head -n 1 | tr '[:upper:]' '[:lower:]' | xargs)
    case "$first" in
        /preview) command=start ;;
        "/preview stop") command=stop ;;
        *) exit 0 ;;
    esac
    role=$(gh api "repos/$REPO/collaborators/$ACTOR/permission" --jq .role_name 2>/dev/null || echo none)
    if ! [[ " admin maintain write " == *" $role "* ]]; then
        say "@$ACTOR only the maintainers start the previews. To try it yourself: [open this pull request in your own codespace]($own_link)."
        exit 0
    fi
elif [ "$EVENT" = pull_request_target ]; then
    # opened: the members get their preview, the others a link to their own codespace
    if ! [[ " OWNER MEMBER COLLABORATOR " == *" $AUTHOR_ASSOCIATION "* ]]; then
        say "To try this pull request in Odoo: [open it in your own codespace]($own_link) (your free GitHub hours, Odoo on port $port, \`admin\` / \`admin\`). A maintainer can also start a shared preview with \`/preview\` once the code was read."
        exit 0
    fi
fi
if [ -z "${PREVIEW_TOKEN:-}" ]; then
    say "The previews are not set up here (no \`PREVIEW_TOKEN\` secret): [open this pull request in your own codespace]($own_link)."
    exit 0
fi

if [ "$command" = stop ]; then
    of_pr "$PR" | while read -r name _; do delete "$name"; done
    say "Preview deleted."
    exit 0
fi

head=$(gh pr view "$PR" --repo "$REPO" --json headRefOid --jq .headRefOid)
display="pr-$PR-${head:0:7}"
name=""
# the preview of these commits: started again; of older commits: rebuilt
while read -r old old_display _; do
    [ -n "$old" ] || continue
    if [ "$old_display" = "$display" ]; then name=$old; else delete "$old"; fi
done < <(of_pr "$PR")

if [ -n "$name" ]; then
    cs api -X POST "user/codespaces/$name/start" > /dev/null 2>&1 || true
else
    # room for this one: the previews used the longest ago go first
    count=$(previews | wc -l)
    if [ "$count" -ge "$max" ]; then
        previews | sort -k4 | head -n $((count - max + 1)) | while read -r old old_display _; do
            echo "Deleting $old_display to make room"
            delete "$old"
        done
    fi
    say "Starting the preview of ${head:0:7}: a few minutes."
    name=$(cs api -X POST "repos/$REPO/pulls/$PR/codespaces" -f display_name="$display" \
        -F idle_timeout_minutes=30 -F retention_period_minutes=10080 --jq .name) || {
        say "The preview could not be created (codespace limits of the account?): [open this pull request in your own codespace]($own_link)."
        exit 1
    }
fi

# the codespace up, its port public, then Odoo answering
for _ in $(seq 1 60); do
    state=$(cs api "user/codespaces/$name" --jq .state 2>/dev/null || echo unknown)
    [ "$state" = Available ] && break
    sleep 10
done
if [ "$state" != Available ]; then
    say "The preview did not start (codespace: $state). \`/preview\` again, or [open it in your own codespace]($own_link)."
    exit 1
fi
url="https://$name-$port.app.github.dev"
public=false
for _ in $(seq 1 30); do
    if cs codespace ports visibility "$port:public" -c "$name" > /dev/null 2>&1; then public=true; break; fi
    sleep 10
done
code=000
for _ in $(seq 1 60); do
    code=$(curl -s -o /dev/null -w '%{http_code}' "$url/web/login" || echo 000)
    [ "$code" = 200 ] && break
    sleep 10
done
if [ "$public" != true ] || [ "$code" != 200 ]; then
    say "The preview started but Odoo does not answer yet at $url (port public: $public, HTTP $code). Try again in a minute, or \`/preview\`."
    exit 1
fi
say "Preview of ${head:0:7}: **$url** (\`admin\` / \`admin\`). It stops after 30 minutes unused: \`/preview\` starts it again, and after new commits builds them. Deleted when this pull request is closed."
