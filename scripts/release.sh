#!/bin/bash
set -e

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

ENV=${1:-""}

echo -e "${BLUE}🚀 Notification Hub Release Script${NC}"
echo "======================================"

# Prompt for environment if not provided
if [ -z "$ENV" ]; then
  echo ""
  echo "Select environment:"
  echo "  1) dev  — any branch, development flavor, Codemagic build artifact only"
  echo "  2) prod — main branch only, production flavor, deploys to Play Store"
  echo ""
  read -r -p "Enter environment (dev/prod): " ENV
fi

if [[ "$ENV" != "dev" && "$ENV" != "prod" ]]; then
  echo -e "${RED}❌ Invalid environment. Use 'dev' or 'prod'${NC}"
  exit 1
fi

# Get the version and check the tag before anything is changed
CURRENT_VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
CURRENT_BUILD=$(grep "^version:" pubspec.yaml | awk '{print $2}' | cut -d'+' -f2)
echo ""
echo -e "Current version : ${YELLOW}$CURRENT_VERSION+$CURRENT_BUILD${NC}"
echo -e "Environment     : ${YELLOW}$ENV${NC}"
echo ""

read -r -p "Enter new version (e.g., 1.0.2) or press enter to keep $CURRENT_VERSION: " VERSION
VERSION=${VERSION:-$CURRENT_VERSION}

if ! [[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo -e "${RED}❌ Invalid version format. Use: major.minor.patch${NC}"
  exit 1
fi

NEW_BUILD=$((CURRENT_BUILD + 1))
TAG="$ENV@$VERSION"

# Fail before touching anything if the tag is already taken.
if ! git fetch -q origin --tags; then
  echo -e "${YELLOW}Warning: could not fetch tags from origin; the tag check only sees local tags.${NC}"
fi
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo -e "${RED}Error: tag $TAG already exists. Enter a new version number.${NC}"
  exit 1
fi

# Prod must run from main
if [ "$ENV" == "prod" ]; then
  CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
  SOURCE_BRANCH="$CURRENT_BRANCH"

  if [ "$CURRENT_BRANCH" != "main" ]; then
    echo ""
    echo -e "${YELLOW}⚠️  Prod release requires main branch (currently on: $CURRENT_BRANCH)${NC}"
    read -r -p "Forward-merge dev → main and switch? (Y/n) " -n 1
    echo
    if [[ $REPLY =~ ^[Nn]$ ]]; then
      echo -e "${RED}❌ Release cancelled${NC}"
      exit 1
    fi

    echo ""
    echo -e "${BLUE}Merging $SOURCE_BRANCH → main...${NC}"
    git fetch origin
    git checkout main
    # Bring local main up to origin/main first so the release builds on it.
    if ! git merge --ff-only origin/main; then
      echo -e "${RED}Error: local main cannot fast-forward to origin/main. Fix it and retry.${NC}"
      git checkout "$SOURCE_BRANCH"
      exit 1
    fi
    if git merge --ff-only "$SOURCE_BRANCH"; then
      echo -e "${GREEN}✅ Fast-forwarded $SOURCE_BRANCH → main${NC}"
    else
      echo -e "${YELLOW}⚠️  Fast-forward not possible — creating merge commit instead.${NC}"
      git merge --no-ff "$SOURCE_BRANCH" -m "chore: merge $SOURCE_BRANCH into main for prod release" || {
        echo -e "${RED}❌ Merge failed. Resolve conflicts and retry.${NC}"
        git merge --abort 2>/dev/null || true
        git checkout "$SOURCE_BRANCH"
        exit 1
      }
      echo -e "${GREEN}✅ Merged $SOURCE_BRANCH → main${NC}"
    fi
  fi
fi

# The build number comes from the branch we release from.
CURRENT_BUILD=$(grep "^version:" pubspec.yaml | awk '{print $2}' | cut -d'+' -f2)
NEW_BUILD=$((CURRENT_BUILD + 1))

echo ""
echo -e "New version : ${GREEN}$VERSION+$NEW_BUILD${NC}"
echo -e "Tag         : ${GREEN}$TAG${NC}"
echo ""

read -r -p "Proceed? (Y/n) " -n 1
echo
if [[ $REPLY =~ ^[Nn]$ ]]; then
  echo -e "${RED}❌ Release cancelled${NC}"
  exit 1
fi

echo ""
echo -e "${BLUE}Step 1: Updating pubspec.yaml${NC}"
TMP_PUBSPEC=$(mktemp)
awk -v version="$VERSION+$NEW_BUILD" '
  /^version:/ { $0 = "version: " version }
  { print }
' pubspec.yaml > "$TMP_PUBSPEC"
mv "$TMP_PUBSPEC" pubspec.yaml
echo -e "${GREEN}✅ Version → $VERSION+$NEW_BUILD${NC}"

echo ""
echo -e "${BLUE}Step 2: Committing${NC}"
git add pubspec.yaml
if git commit -m "chore: bump to $VERSION ($ENV)"; then
  echo -e "${GREEN}✅ Committed${NC}"
else
  echo -e "${YELLOW}⚠️  Nothing to commit${NC}"
fi

echo ""
echo -e "${BLUE}Step 3: Tagging as $TAG${NC}"
git tag "$TAG"
echo -e "${GREEN}✅ Tagged: $TAG${NC}"

echo ""
echo -e "${BLUE}Step 4: Pushing${NC}"
BRANCH=$(git rev-parse --abbrev-ref HEAD)
git push origin "$BRANCH" "$TAG"
echo -e "${GREEN}✅ Pushed branch + tag${NC}"

echo ""
echo -e "${GREEN}✅ Release triggered!${NC}"
echo ""
if [ "$ENV" == "prod" ]; then
  echo -e "${YELLOW}📱 Play Store:${NC} Uploading to internal testing..."
else
  echo -e "${YELLOW}📦 Dev APK:${NC} Build artifact will be available from the Codemagic build"
fi
echo ""
echo -e "${YELLOW}📊 Monitor:${NC} https://github.com/appkari/notification_hub/actions"
echo ""
