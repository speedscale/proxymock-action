#!/usr/bin/env bash
set -euo pipefail

script="$PWD/.github/update-v1.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git init -q --bare "$tmp/remote"
git init -q "$tmp/local"
cd "$tmp/local"
git remote add origin "$tmp/remote"
git config user.name Test
git config user.email test@example.org
git commit -qm first --allow-empty
git tag v1
git tag v1.9.0
git push -q origin refs/tags/v1
git commit -qm second --allow-empty
git tag -a v1.10.0 -m release

cat > releases.json <<'EOF'
[{"tag_name":"v1.9.0","draft":false,"prerelease":false},
 {"tag_name":"v2.0.0","draft":false,"prerelease":false},
 {"tag_name":"v1.11.0","draft":true,"prerelease":false},
 {"tag_name":"v1.12.0","draft":false,"prerelease":true},
 {"tag_name":"v1.13.0-rc.1","draft":false,"prerelease":false}]
[{"tag_name":"v1.10.0","draft":false,"prerelease":false}]
EOF
bash "$script" < releases.json
test "$(git --git-dir="$tmp/remote" rev-parse refs/tags/v1)" = "$(git rev-parse HEAD)"
git fetch -q --force origin tag v1
bash "$script" < releases.json

if bash "$script" 2>error.log <<< '[{"tag_name":"v1.9.0","draft":false,"prerelease":false}]'; then
  echo "Unexpected rollback" >&2
  exit 1
fi
grep -q 'Refusing to move v1' error.log

# Another publisher advances v1 after checkout.
git commit -qm third --allow-empty
git tag v1.10.1
git commit -qm fourth --allow-empty
git push -q --force origin HEAD:refs/tags/v1
if LC_ALL=C bash "$script" 2>error.log <<< '[{"tag_name":"v1.10.1","draft":false,"prerelease":false}]'; then
  echo "Overwrote a concurrent update" >&2
  exit 1
fi
grep -q 'stale info' error.log
test "$(git --git-dir="$tmp/remote" rev-parse refs/tags/v1)" = "$(git rev-parse HEAD)"
