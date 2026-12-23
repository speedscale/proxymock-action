#!/usr/bin/env bash
set -euo pipefail

# A delayed event or manual run must use the highest published version.
latest=$(jq -rs '
  .[][] | select(.draft == false and .prerelease == false) | .tag_name
  | select(test("^v1[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$"))
' | sort -V | tail -n 1)
if [[ -z "$latest" ]]; then
  echo "No stable v1 release found" >&2
  exit 1
fi

current=$(git rev-parse --verify refs/tags/v1)
target=$(git rev-parse --verify "refs/tags/$latest^{commit}")
if [[ "$current" == "$target" ]]; then
  echo "v1 already points to $latest"
  exit 0
fi
if ! git merge-base --is-ancestor "$current" "$target"; then
  echo "Refusing to move v1 backwards or across branches to $latest" >&2
  exit 1
fi

echo "Updating v1 to $latest ($target)"
git push --force-with-lease="refs/tags/v1:$current" origin "$target:refs/tags/v1"
