#!/usr/bin/env bash
# Tests for scripts/release.sh. Builds throwaway repositories (a bare "origin" plus
# a clone, branches main and dev) in a temp dir; never touches the real repository.
#
#   bash scripts/test_release.sh
#   RELEASE_SH=/path/to/modified/release.sh bash scripts/test_release.sh   # mutation runs
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
RELEASE_SH=${RELEASE_SH:-$HERE/release.sh}
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/release-test.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT

# Never reach a real gh (it could open real PRs): every case runs with this stub first on PATH.
mkdir -p "$ROOT/stubbin"
printf '#!/bin/sh\necho "$@" >> "%s/gh-global.log"\nexit 0\n' "$ROOT" >"$ROOT/stubbin/gh"
chmod +x "$ROOT/stubbin/gh"
export PATH="$ROOT/stubbin:$PATH"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_TERMINAL_PROMPT=0

PASS=0
FAIL=0
T="" W="" O="" OUT="" RC=0

ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -z "${2:-}" ] || echo "       $2" | head -8; }

# check NAME COMMAND...: passes when the command succeeds.
check() { local n=$1; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }

g() { git -C "$W" "$@"; }
go() { git -C "$O" "$@"; }

# new_env: fresh origin (main, dev), a work clone on main, and a push-logging hook.
new_env() {
  T=$(mktemp -d "$ROOT/case.XXXXXX")
  O=$T/origin.git W=$T/work
  git init -q --bare -b main "$O"
  git clone -q "$O" "$T/seed" 2>/dev/null
  (
    cd "$T/seed" || exit 1
    git switch -q -c main
    printf 'name: demo\nversion: 1.0.0+1\n' >pubspec.yaml
    git add . && git commit -q -m init && git push -q origin main
    git switch -q -c dev
    echo notes >notes.txt
    git add . && git commit -q -m "dev work" && git push -q origin dev
  )
  git clone -q "$O" "$W" 2>/dev/null
  cat >"$O/hooks/pre-receive" <<HOOK
#!/bin/sh
while read old new ref; do echo "\$ref" >> "$T/pushed.log"; done
[ -e "$T/fail-push" ] && { echo "rejected by test hook" >&2; exit 1; }
exit 0
HOOK
  chmod +x "$O/hooks/pre-receive"
  : >"$T/pushed.log"
}

# rel ARGS...: run release.sh in the work clone, capture OUT and RC.
rel() { RC=0; OUT=$(cd "$W" && bash "$RELEASE_SH" "$@" 2>&1) || RC=$?; }

has() { [[ $OUT == *"$1"* ]]; }
snapshot() {
  g for-each-ref refs/heads refs/tags
  g status --porcelain
  g rev-parse HEAD
  g symbolic-ref -q HEAD
  go for-each-ref
}
refused() { # NAME SUBSTRING
  if [ "$RC" -ne 0 ] && has "$2"; then ok "$1"; else bad "$1" "rc=$RC out=$OUT"; fi
}
succeeded() { # NAME SUBSTRING
  if [ "$RC" -eq 0 ] && has "$2"; then ok "$1"; else bad "$1" "rc=$RC out=$OUT"; fi
}
pushed_only_bump() { ! grep -qv '^refs/heads/release/bump-' "$T/pushed.log"; }

echo "tag"
new_env; echo dirty >>"$W/pubspec.yaml"
rel tag; refused "tag refused on dirty tree" "uncommitted changes"
check "dirty tree: no tag created" test -z "$(g tag)"

new_env; g switch -q -c dev origin/dev
rel tag; refused "tag refused when HEAD != origin/main" "is not origin/main"

new_env; echo x >"$W/x.txt"; g add x.txt; g commit -q -m local
rel tag; refused "tag refused when local main is ahead of origin/main" "1 ahead"

new_env
( cd "$T/seed" && git switch -q main && echo m >m.txt && git add . && git commit -q -m "main moves" && git push -q origin main )
rel tag; refused "tag refused when local main is behind origin/main" "1 behind"

new_env
( cd "$T/seed" && git tag prod@1.0.0 main && git push -q origin prod@1.0.0 )
rel tag; refused "tag refused when tag exists on origin" "already exists on origin"

new_env; g tag prod@1.0.0 origin/dev
rel tag; refused "tag refused when a local tag points elsewhere" "different commit"

new_env; g tag prod@1.0.0
rel tag; refused "tag refused when it exists locally (not pushed)" "not on origin"

new_env
rel tag prod 1.2.3; refused "tag refused on version mismatch" "requested version 1.2.3"

new_env; g remote set-url origin "$T/nowhere.git"
rel tag; refused "tag refused when origin cannot be fetched" "cannot fetch"

new_env; before=$(snapshot)
rel tag --dry-run
succeeded "tag --dry-run prints the plan" "would create annotated tag prod@1.0.0"
check "tag --dry-run changes nothing" test "$before" = "$(snapshot)"

new_env
rel tag
succeeded "tag creates tag and prints push command" "git push origin refs/tags/prod@1.0.0"
check "tag is annotated" test "$(g cat-file -t prod@1.0.0 2>/dev/null)" = tag
check "tag not pushed without --push" test -z "$(go tag)"
new_env; rel tag --push
check "tag --push pushes only the tag" bash -c "[ \"\$(git -C '$O' tag)\" = prod@1.0.0 ] && [ \"\$(cat '$T/pushed.log')\" = refs/tags/prod@1.0.0 ]"

echo "bump"
new_env; echo dirty >>"$W/pubspec.yaml"
rel bump patch; refused "bump refused on dirty tree" "uncommitted changes"

new_env; g remote set-url origin "$T/nowhere.git"
rel bump patch; refused "bump refused when origin/dev cannot be fetched" "cannot fetch"

new_env
rel bump 1.0.x; refused "bump refused on invalid version" "invalid version"
rel prod; refused "legacy 'release.sh prod' refused with guidance" "release.sh bump"

# Stale local dev: origin/dev gets a new commit, local dev does not.
new_env
g switch -q -c dev origin/dev
( cd "$T/seed" && git switch -q dev && echo more >more.txt && git add . && git commit -q -m "dev moves on" && git push -q origin dev )
g switch -q main
main_before=$(go rev-parse main)
mkdir -p "$T/fakebin"; printf '#!/bin/sh\necho "$@" >> "%s/gh.log"\n' "$T" >"$T/fakebin/gh"; chmod +x "$T/fakebin/gh"
: >"$T/pushed.log"
RC=0; OUT=$(cd "$W" && PATH="$T/fakebin:$PATH" bash "$RELEASE_SH" bump patch 2>&1) || RC=$?
succeeded "bump patch succeeds" "Pushed release/bump-1.0.1"
check "bump branch is based on origin/dev, not stale local dev" bash -c "git -C '$W' merge-base --is-ancestor \$(git -C '$O' rev-parse dev) release/bump-1.0.1 && ! git -C '$W' merge-base --is-ancestor \$(git -C '$W' rev-parse dev) \$(git -C '$W' rev-parse dev)~0 2>/dev/null; git -C '$W' log --format=%s release/bump-1.0.1 | head -2 | tr '\n' ' ' | grep -q 'bump version to 1.0.1+2 dev moves on'"
check "bump commit sets version 1.0.1+2" bash -c "git -C '$W' show release/bump-1.0.1:pubspec.yaml | grep -qx 'version: 1.0.1+2'"
check "origin/main untouched by bump" test "$main_before" = "$(go rev-parse main)"
check "bump pushed only release/bump-* branches" pushed_only_bump
check "bump restored the original branch" test "$(g symbolic-ref --short HEAD)" = main
check "bump asked gh for a PR to dev" bash -c "grep -q -- '--base dev --head release/bump-1.0.1' '$T/gh.log'"
check "local main unchanged" test "$(g rev-parse main)" = "$main_before"

# Behind current branch
new_env
g switch -q -c dev origin/dev
( cd "$T/seed" && git switch -q dev && echo more >more.txt && git add . && git commit -q -m "dev moves on" && git push -q origin dev )
rel bump patch; refused "bump refused when the current branch is behind its upstream" "behind"

# Detached HEAD: the checkout is restored to the same commit.
new_env
g switch -q --detach main
det_sha=$(g rev-parse HEAD)
rel bump patch
succeeded "bump from a detached HEAD succeeds" "Pushed release/bump-1.0.1"
check "bump from a detached HEAD restores the detached commit" bash -c "[ -z \"\$(git -C '$W' symbolic-ref -q HEAD || true)\" ] && [ \"\$(git -C '$W' rev-parse HEAD)\" = '$det_sha' ]"

# Dry run
new_env; before=$(snapshot)
rel bump minor --dry-run
succeeded "bump --dry-run prints the plan" "would create release/bump-1.1.0 from origin/dev"
check "bump --dry-run changes nothing" test "$before" = "$(snapshot)"
check "bump --dry-run pushes nothing" test ! -s "$T/pushed.log"

# Partial run: push rejected, then rerun
new_env; touch "$T/fail-push"
rel bump patch; refused "bump reports a failed push" "push of release/bump-1.0.1 failed"
check "partial run left the local branch" g rev-parse -q --verify refs/heads/release/bump-1.0.1 >/dev/null
rm -f "$T/fail-push"
rel bump patch
succeeded "rerun reuses the branch and pushes" "Reusing existing local branch"
check "rerun pushed the branch" test -n "$(go rev-parse -q --verify refs/heads/release/bump-1.0.1)"
: >"$T/pushed.log"
rel bump patch
succeeded "third run reuses the pushed branch" "already pushed"
check "third run pushes nothing again" test ! -s "$T/pushed.log"
# Branch only on origin (local copy deleted): explicit message, no changes.
g branch -D release/bump-1.0.1 >/dev/null
rel bump patch
succeeded "remote-only branch: message and PR command" "already on origin"

# Conflicting leftover branch
new_env; g branch --no-track release/bump-1.0.1 origin/dev
rel bump patch; refused "bump refuses an unrelated leftover branch with an explicit message" "git branch -D release/bump-1.0.1"

# Released version
new_env; ( cd "$T/seed" && git tag prod@1.0.1 main && git push -q origin prod@1.0.1 )
rel bump patch; refused "bump refused when prod tag for that version exists" "already exists"

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
