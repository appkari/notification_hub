#!/usr/bin/env bash
# Release helper for Notification Hub (see RELEASE_GUIDE.md).
#
#   scripts/release.sh bump [X.Y.Z|major|minor|patch] [--dry-run]
#       Branch release/bump-X.Y.Z from origin/dev, bump pubspec.yaml, commit,
#       push that branch and open a PR to dev. Never touches main.
#   scripts/release.sh tag [prod|dev] [X.Y.Z] [--push] [--dry-run]
#       Annotated tag on the exact commit origin/main (prod) or origin/dev (dev).
#       Prints the push command; pushes the tag only with --push.
#
# Pushing a prod@ tag starts a production build, so nothing here pushes a tag
# unless --push is given, and nothing here ever pushes a branch other than the
# release/bump-* branch.
set -euo pipefail

REMOTE=origin
MAIN_BRANCH=main
DEV_BRANCH=dev
REPO_SLUG=appkari/notification_hub

DRY_RUN=0
PUSH_TAG=0

die() { echo "Error: $*" >&2; exit 1; }
info() { echo "$*"; }
warn() { echo "Warning: $*" >&2; }
plan() { echo "[dry-run] $*"; }

usage() {
  cat <<'USAGE'
Usage:
  release.sh bump [X.Y.Z|major|minor|patch] [--dry-run]
  release.sh tag [prod|dev] [X.Y.Z] [--push] [--dry-run]

bump  Makes release/bump-X.Y.Z from origin/dev with the version bump, pushes it
      and opens a PR to dev. Merge the PR, then merge dev into main through your
      normal flow, then run "tag".
tag   Creates the annotated tag prod@X.Y.Z (default) on HEAD. Refuses unless the
      tree is clean, HEAD is exactly origin/main, pubspec.yaml has version X.Y.Z
      and the tag exists neither locally nor on origin. "tag dev" does the same
      against origin/dev for dev@X.Y.Z. Without --push the push command is only
      printed.
--dry-run  Run every check, print what would happen, change nothing (git fetch
           still refreshes origin/* tracking refs; no tag or branch is created).
USAGE
}

require_repo() {
  git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git repository"
  cd "$(git rev-parse --show-toplevel)"
  [ -f pubspec.yaml ] || die "pubspec.yaml not found in the repository root"
}

require_clean_tree() {
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    git status --short --untracked-files=no >&2
    die "working tree has uncommitted changes to tracked files. Commit or stash them first."
  fi
}

# fetch_branch NAME: refresh refs/remotes/origin/NAME or fail.
fetch_branch() {
  git fetch -q "$REMOTE" "+refs/heads/$1:refs/remotes/$REMOTE/$1" \
    || die "cannot fetch $REMOTE/$1. Check the network and the remote, then retry."
}

# remote_tag_exists TAG: 0 if on origin, 1 if not; dies when origin is unreachable.
remote_tag_exists() {
  local out
  out=$(git ls-remote --tags "$REMOTE" "refs/tags/$1") \
    || die "cannot list tags on $REMOTE; refusing because the tag check would be incomplete."
  [ -n "$out" ]
}

local_tag_exists() { git rev-parse -q --verify "refs/tags/$1" >/dev/null; }

# parse_version TEXT: sets PV (X.Y.Z) and PB (build number) from pubspec text.
parse_version() {
  local line
  line=$(printf '%s\n' "$1" | sed -n 's/^version:[[:space:]]*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)+\([0-9][0-9]*\)[[:space:]]*$/\1 \2/p' | head -1)
  [ -n "$line" ] || die "pubspec.yaml has no 'version: X.Y.Z+N' line"
  PV=${line% *}
  PB=${line#* }
}

valid_version() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# ---------------------------------------------------------------- bump
cmd_bump() {
  local target=${1:-}
  if [ -z "$target" ]; then
    if [ -t 0 ]; then
      read -r -p "New version (X.Y.Z, or major/minor/patch): " target
    else
      die "no version given. Usage: release.sh bump X.Y.Z|major|minor|patch"
    fi
  fi

  require_repo
  require_clean_tree

  local orig_branch
  orig_branch=$(git symbolic-ref -q --short HEAD || true)
  local orig_sha
  orig_sha=$(git rev-parse HEAD)

  fetch_branch "$DEV_BRANCH"

  # Refuse when the branch we are on is behind its upstream (stale work).
  if [ -n "$orig_branch" ] && git rev-parse -q --verify "$orig_branch@{upstream}" >/dev/null 2>&1; then
    local up behind
    up=$(git rev-parse --abbrev-ref "$orig_branch@{upstream}")
    if [ "${up%%/*}" = "$REMOTE" ]; then
      git fetch -q "$REMOTE" "+refs/heads/${up#*/}:refs/remotes/$up" 2>/dev/null \
        || warn "could not refresh $up; the behind check uses the last known state."
    fi
    behind=$(git rev-list --count "$orig_branch..$up")
    if [ "$behind" -gt 0 ]; then
      die "local branch $orig_branch is $behind commit(s) behind $up. Run 'git pull --ff-only' (or switch branch) and retry. The bump itself is made from $REMOTE/$DEV_BRANCH, not from local branches."
    fi
  fi

  parse_version "$(git show "$REMOTE/$DEV_BRANCH:pubspec.yaml")"
  local cur_ver=$PV cur_build=$PB
  local ma mi pa new_ver
  IFS=. read -r ma mi pa <<<"$cur_ver"
  case "$target" in
    major) new_ver="$((ma + 1)).0.0" ;;
    minor) new_ver="$ma.$((mi + 1)).0" ;;
    patch) new_ver="$ma.$mi.$((pa + 1))" ;;
    *)
      valid_version "$target" || die "invalid version '$target'. Use X.Y.Z, major, minor or patch."
      new_ver=$target
      ;;
  esac
  local new_build=$((cur_build + 1))
  local new_full="$new_ver+$new_build"
  local tag="prod@$new_ver"
  local branch="release/bump-$new_ver"
  [ "$branch" != "$MAIN_BRANCH" ] || die "internal error: bump branch must not be $MAIN_BRANCH"

  info "$REMOTE/$DEV_BRANCH version : $cur_ver+$cur_build"
  info "New version         : $new_full"
  info "Bump branch         : $branch (PR to $DEV_BRANCH)"

  if local_tag_exists "$tag" || remote_tag_exists "$tag"; then
    die "tag $tag already exists (version $new_ver is already released). Choose a newer version."
  fi

  # Decide between create and reuse after an earlier partial run.
  local have_local=0 have_remote=0 mode=create
  git rev-parse -q --verify "refs/heads/$branch" >/dev/null && have_local=1
  local rline
  rline=$(git ls-remote --heads "$REMOTE" "refs/heads/$branch") \
    || die "cannot list branches on $REMOTE; refusing."
  [ -n "$rline" ] && have_remote=1

  if [ "$have_local" = 1 ]; then
    local lsha ahead bver
    lsha=$(git rev-parse "refs/heads/$branch")
    ahead=$(git rev-list --count "$REMOTE/$DEV_BRANCH..$branch")
    parse_version "$(git show "$branch:pubspec.yaml")"
    bver="$PV+$PB"
    if [ "$ahead" != 1 ] || [ "$bver" != "$new_full" ]; then
      die "local branch $branch exists from an earlier run but is not a single bump commit on $REMOTE/$DEV_BRANCH with version $new_full (it has $ahead commit(s), version $bver). Inspect it, or delete it with 'git branch -D $branch' and rerun."
    fi
    if [ "$have_remote" = 1 ]; then
      local rsha=${rline%%[[:space:]]*}
      [ "$rsha" = "$lsha" ] || die "$branch differs between local and $REMOTE. Resolve it by hand (delete the stale one) and rerun."
    fi
    mode=reuse
  elif [ "$have_remote" = 1 ]; then
    info "Branch $branch is already on $REMOTE; nothing to create."
    print_pr_help "$branch" "$new_full"
    return 0
  fi

  if [ "$DRY_RUN" = 1 ]; then
    if [ "$mode" = reuse ]; then
      plan "would reuse the existing local branch $branch ($new_full)"
    else
      plan "would create $branch from $REMOTE/$DEV_BRANCH and set version: $new_full"
      plan "would commit: chore(release): bump version to $new_full"
    fi
    [ "$have_remote" = 1 ] || plan "would push $branch to $REMOTE (only that branch)"
    plan "would open a PR $branch -> $DEV_BRANCH (gh pr create, or print the command)"
    return 0
  fi

  if [ "$mode" = create ]; then
    git switch -q --no-track -c "$branch" "$REMOTE/$DEV_BRANCH"
    local tmp
    tmp=$(mktemp)
    sed "s/^version:.*/version: $new_full/" pubspec.yaml >"$tmp"
    cat "$tmp" >pubspec.yaml
    rm -f "$tmp"
    parse_version "$(cat pubspec.yaml)"
    [ "$PV+$PB" = "$new_full" ] || die "failed to write the new version into pubspec.yaml"
    git add pubspec.yaml
    git commit -q -m "chore(release): bump version to $new_full"
    info "Committed the bump on $branch."
  else
    if [ "$have_remote" = 1 ]; then
      info "Branch $branch is already pushed; reusing it."
    else
      info "Reusing existing local branch $branch."
    fi
  fi

  local push_failed=0
  if [ "$have_remote" = 0 ]; then
    git push -q -u "$REMOTE" "refs/heads/$branch:refs/heads/$branch" || push_failed=1
    [ "$push_failed" = 1 ] || info "Pushed $branch."
  fi

  if [ -n "$orig_branch" ]; then
    if [ "$(git symbolic-ref -q --short HEAD || true)" != "$orig_branch" ]; then
      git switch -q "$orig_branch"
    fi
  else
    # Started from a detached HEAD: go back to the same commit.
    git switch -q --detach "$orig_sha"
  fi
  [ "$push_failed" = 0 ] \
    || die "push of $branch failed. Fix access and rerun the same command; the local branch $branch is reused."

  open_pr "$branch" "$new_full"
}

pr_cmd() {
  printf 'gh pr create --repo %s --base %s --head %s --title %q --body %q' \
    "$REPO_SLUG" "$DEV_BRANCH" "$1" "chore(release): bump version to $2" \
    "Version bump for the release. After merging: merge dev into main, then run scripts/release.sh tag."
}

print_pr_help() {
  info "Open the PR with:"
  info "  $(pr_cmd "$1" "$2")"
}

open_pr() {
  local branch=$1 full=$2
  if ! command -v gh >/dev/null 2>&1; then
    info "gh not found. Open the PR with:"
    info "  $(pr_cmd "$branch" "$full")"
    return 0
  fi
  local existing
  if existing=$(gh pr list --repo "$REPO_SLUG" --head "$branch" --base "$DEV_BRANCH" --state open --json url --jq '.[0].url' 2>/dev/null) && [ -n "$existing" ]; then
    info "PR already open: $existing"
    return 0
  fi
  if gh pr create --repo "$REPO_SLUG" --base "$DEV_BRANCH" --head "$branch" \
    --title "chore(release): bump version to $full" \
    --body "Version bump for the release. After merging: merge dev into main, then run scripts/release.sh tag."; then
    return 0
  fi
  warn "gh pr create failed. The branch is pushed; rerun this command to retry, or run:"
  info "  $(pr_cmd "$branch" "$full")"
  return 1
}

# ---------------------------------------------------------------- tag
cmd_tag() {
  local env=prod want_version=""
  local a
  for a in "$@"; do
    case "$a" in
      prod | dev) env=$a ;;
      *)
        valid_version "$a" || die "unknown argument '$a'"
        want_version=$a
        ;;
    esac
  done

  require_repo
  require_clean_tree

  local branch
  if [ "$env" = prod ]; then branch=$MAIN_BRANCH; else branch=$DEV_BRANCH; fi
  fetch_branch "$branch"

  local head remote_head
  head=$(git rev-parse HEAD)
  remote_head=$(git rev-parse "refs/remotes/$REMOTE/$branch")
  if [ "$head" != "$remote_head" ]; then
    local ahead behind
    ahead=$(git rev-list --count "$REMOTE/$branch..HEAD")
    behind=$(git rev-list --count "HEAD..$REMOTE/$branch")
    die "HEAD ($(git rev-parse --short HEAD)) is not $REMOTE/$branch ($(git rev-parse --short "$remote_head")): $ahead ahead, $behind behind. Check out the merged $branch commit ('git switch $branch && git pull --ff-only') and retry."
  fi

  parse_version "$(cat pubspec.yaml)"
  if [ -n "$want_version" ] && [ "$want_version" != "$PV" ]; then
    die "requested version $want_version but pubspec.yaml on $REMOTE/$branch is $PV+$PB. Merge the bump PR first."
  fi
  local tag="$env@$PV"

  if remote_tag_exists "$tag"; then
    die "tag $tag already exists on $REMOTE. Bump to a new version first."
  fi
  if local_tag_exists "$tag"; then
    if [ "$(git rev-parse "refs/tags/$tag^{commit}")" = "$head" ]; then
      info "Tag $tag exists locally on HEAD but not on $REMOTE (an earlier run did not push)."
      info "Push it when ready:  git push $REMOTE refs/tags/$tag"
      return 1
    fi
    die "local tag $tag exists on a different commit. Delete it ('git tag -d $tag') after checking it is unused."
  fi

  info "Tag        : $tag ($PV+$PB)"
  info "Commit     : $(git rev-parse --short HEAD) = $REMOTE/$branch"
  if [ "$DRY_RUN" = 1 ]; then
    plan "would create annotated tag $tag on HEAD"
    if [ "$PUSH_TAG" = 1 ]; then
      plan "would push: git push $REMOTE refs/tags/$tag"
    else
      plan "would print the push command (no --push)"
    fi
    return 0
  fi

  git tag -a "$tag" -m "Release $tag" HEAD
  info "Created annotated tag $tag."
  if [ "$PUSH_TAG" = 1 ]; then
    git push "$REMOTE" "refs/tags/$tag" \
      || die "tag push failed. Retry with: git push $REMOTE refs/tags/$tag"
    info "Pushed $tag. Codemagic starts the build."
  else
    info "Not pushed. Pushing the tag starts the build; to do it:"
    info "  git push $REMOTE refs/tags/$tag"
  fi
}

# ---------------------------------------------------------------- main
main() {
  local cmd=${1:-}
  [ $# -gt 0 ] && shift
  local rest=() a
  for a in "$@"; do
    case "$a" in
      --dry-run) DRY_RUN=1 ;;
      --push) PUSH_TAG=1 ;;
      -h | --help) usage; exit 0 ;;
      *) rest+=("$a") ;;
    esac
  done
  case "$cmd" in
    bump)
      [ "$PUSH_TAG" = 0 ] || die "--push only applies to 'tag'"
      [ "${#rest[@]}" -le 1 ] || die "bump takes one version argument"
      cmd_bump "${rest[0]:-}"
      ;;
    tag)
      cmd_tag ${rest[@]+"${rest[@]}"}
      ;;
    prod | dev)
      die "'release.sh $cmd' no longer bumps, tags and pushes in one go. Use 'release.sh bump X.Y.Z' (opens a PR to dev), then after the merge 'release.sh tag $cmd'."
      ;;
    -h | --help | help | "")
      usage
      [ -n "$cmd" ] || exit 1
      ;;
    *)
      usage >&2
      die "unknown command '$cmd'"
      ;;
  esac
}

main "$@"
