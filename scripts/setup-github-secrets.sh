#!/bin/bash
# Upload the GitHub Actions secrets the workflows in .github/workflows use.
#
# Values are piped to `gh secret set` and never printed.
#
# Usage:
#   PLAY_STORE_SERVICE_ACCOUNT_FILE=/path/to/service-account.json \
#     scripts/setup-github-secrets.sh [owner/repo]
#
# Android signing is not a GitHub secret: Codemagic holds the keystore and
# key.properties values (see codemagic.yaml).

set -euo pipefail

cd "$(dirname "$0")/.."

REPO="${1:-}"
REPO_ARGS=()
if [ -n "$REPO" ]; then
  REPO_ARGS=(--repo "$REPO")
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: the GitHub CLI (gh) is required." >&2
  exit 1
fi

# Secret names the workflows really reference.
USED=()
while IFS= read -r name; do
  [ -n "$name" ] && [ "$name" != "GITHUB_TOKEN" ] && USED+=("$name")
done < <(
  grep -rhoE 'secrets\.[A-Za-z_][A-Za-z0-9_]*' .github/workflows \
    | sed 's/^secrets\.//' | sort -u || true
)

if [ "${#USED[@]}" -eq 0 ]; then
  echo "No secrets referenced in .github/workflows." >&2
  exit 1
fi

echo "Secrets used by .github/workflows:"
printf '  %s\n' "${USED[@]}"
echo ""

# Returns the file that holds the value for a secret name.
source_file_for() {
  case "$1" in
    PLAY_STORE_SERVICE_ACCOUNT) echo "${PLAY_STORE_SERVICE_ACCOUNT_FILE:-}" ;;
    *) echo "" ;;
  esac
}

# True when the file holds valid JSON.
is_json() {
  if command -v jq >/dev/null 2>&1; then
    jq -e . "$1" >/dev/null 2>&1
  else
    python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1" >/dev/null 2>&1
  fi
}

# Check every value first so nothing is uploaded when one is missing.
FAILED=0
for name in "${USED[@]}"; do
  file="$(source_file_for "$name")"
  if [ -z "$file" ]; then
    if [ "$name" = "PLAY_STORE_SERVICE_ACCOUNT" ]; then
      echo "Error: set PLAY_STORE_SERVICE_ACCOUNT_FILE to the service account JSON file." >&2
    else
      echo "Error: no source known for $name. Set it by hand with: gh secret set $name" >&2
    fi
    FAILED=1
  elif [ ! -s "$file" ]; then
    echo "Error: value for $name is missing or empty ($file)." >&2
    FAILED=1
  elif ! is_json "$file"; then
    echo "Error: value for $name is not valid JSON ($file)." >&2
    FAILED=1
  fi
done
if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

for name in "${USED[@]}"; do
  file="$(source_file_for "$name")"
  gh secret set "$name" ${REPO_ARGS[@]+"${REPO_ARGS[@]}"} < "$file"
  echo "Set $name"
done

echo ""
echo "Done."
