#!/usr/bin/env bash
# Points a submodule to another version, without downloading it.   scripts/set-version.sh ffmpeg n9.1
set -euo pipefail
cd "$(dirname "$0")/.."
name=$1 tag=$2
url=$(git config -f .gitmodules "submodule.sources/$name.url")
# An annotated tag has a second line, ending in ^{}, with the commit itself.
commit=$(git ls-remote "$url" "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1)
[ -n "$commit" ] || { echo "$url has no tag $tag" >&2; exit 1; }
git config -f .gitmodules "submodule.sources/$name.tag" "$tag"
git update-index --cacheinfo "160000,$commit,sources/$name"
git add .gitmodules
echo "$name is now $tag ($commit). Commit and push to build it."
