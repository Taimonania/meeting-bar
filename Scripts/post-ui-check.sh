#!/bin/bash
set -euo pipefail

pr=${1:-}
evidence=${2:-}
if [[ ! "$pr" =~ ^[1-9][0-9]*$ || ! -f "$evidence/result.txt" ]]; then
    echo 'Usage: Scripts/post-ui-check.sh PR /path/to/ui-check-evidence' >&2
    exit 2
fi

result=$(< "$evidence/result.txt")
case "$result" in
    'Peekaboo Accessibility flows and app-rendered screenshots passed.' | \
    'App-rendered screenshots only. Peekaboo Bridge Accessibility was unavailable.') ;;
    *) echo 'Post only screenshots from a completed UI fixture check.' >&2; exit 1 ;;
esac

export GH_TOKEN="$(gh auth token --user Taimonania)"
test -n "$GH_TOKEN"
repo=Taimonania/meeting-creator
url="https://github.com/$repo.git"
revision=$(git rev-parse HEAD)
if [[ "$(gh pr view "$pr" --repo "$repo" --json headRefOid --jq .headRefOid)" != "$revision" ]]; then
    echo 'The checkout must match the PR head.' >&2
    exit 1
fi

shopt -s nullglob
images=("$evidence"/[0-9][0-9]-*.png)
[[ ${#images[@]} -gt 0 ]] || { echo 'No UI screenshots to post.' >&2; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export GIT_INDEX_FILE="$scratch/index"
prefix="pr-$pr/$revision/${evidence##*/}"
git_remote() {
    GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c 'credential.helper=!gh auth git-credential' "$@"
}
for attempt in 1 2 3; do
    parent=
    if [[ -n "$(git_remote ls-remote --heads "$url" refs/heads/pr-assets)" ]]; then
        git_remote fetch --no-tags "$url" refs/heads/pr-assets
        parent=$(git rev-parse FETCH_HEAD)
        git read-tree "$parent"
    else
        git read-tree --empty
    fi
    for image in "${images[@]}"; do
        digest=$(git hash-object -w -- "$image")
        git update-index --add --cacheinfo 100644 "$digest" "$prefix/${image##*/}"
    done
    tree=$(git write-tree)
    if [[ -n "$parent" ]]; then
        commit=$(git commit-tree "$tree" -p "$parent" -m "UI check screenshots for PR #$pr")
    else
        commit=$(git commit-tree "$tree" -m "UI check screenshots for PR #$pr")
    fi
    if git_remote push "$url" "$commit:refs/heads/pr-assets"; then break; fi
    if [[ "$attempt" == 3 ]]; then exit 1; fi
done

body="$scratch/comment.md"
{
    printf '## MeetingCreator UI fixture check\n\n'
    printf '%s\n' "$result"
    printf '\nPR head `%s`.\n' "$revision"
    for image in "${images[@]}"; do
        name=${image##*/}
        printf '\n![%s](https://raw.githubusercontent.com/%s/%s/%s/%s)\n' "${name%.png}" "$repo" "$commit" "$prefix" "$name"
    done
} > "$body"
gh pr comment "$pr" --repo "$repo" --body-file "$body"
