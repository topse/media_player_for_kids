#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────
# publish-to-github.sh
#
# Publishes a tagged revision to GitHub as a single squashed commit on
# the local 'github-release' branch. Each release is parented on the
# previous one, producing a clean linear history on GitHub with no
# private development details.
#
# Prerequisites:
#   git remote add github git@github.com:<user>/<repo>.git
#
# Usage:
#   ./publish-to-github.sh <tag-name>
# ─────────────────────────────────────────────────────────────────────
set -euo pipefail

readonly REMOTE="github"
readonly RELEASE_BRANCH="github-release"

# ── Helpers ──────────────────────────────────────────────────────────

usage() {
    cat <<EOF
Usage: $(basename "$0") <tag-name>

Publishes the file snapshot of <tag-name> as a new commit on the
'${RELEASE_BRANCH}' branch and pushes it to the '${REMOTE}' remote.

GitHub sees a clean linear history — one commit per release, no
development noise.
EOF
    exit 1
}

die() {
    echo "Error: $1" >&2
    exit 1
}

# ── Validation ───────────────────────────────────────────────────────

[[ $# -eq 1 ]] || usage

readonly TAG="$1"

git rev-parse "${TAG}^{commit}" &>/dev/null \
    || die "Tag '${TAG}' does not exist or is not a valid commit-ish."

git remote get-url "${REMOTE}" &>/dev/null \
    || die "Remote '${REMOTE}' is not configured. Add it with:\n  git remote add ${REMOTE} <url>"

# ── Resolve source commit ───────────────────────────────────────────

readonly SOURCE_COMMIT=$(git rev-parse "${TAG}^{commit}")
readonly SOURCE_TREE=$(git rev-parse "${TAG}^{tree}")
readonly SOURCE_MSG=$(git log -1 --format='%B' "${SOURCE_COMMIT}")

# ── Sync the release branch with GitHub ─────────────────────────────
# Releases may have been published from another machine. Building on a stale
# local branch would drop those releases from the GitHub history.

REMOTE_HEAD=$(git ls-remote "${REMOTE}" refs/heads/main | cut -f1) \
    || die "Cannot reach '${REMOTE}'. Nothing was published."

if [[ -n "${REMOTE_HEAD}" ]]; then
    git fetch --quiet "${REMOTE}" "+refs/heads/main:refs/remotes/${REMOTE}/main" \
        || die "Cannot fetch from '${REMOTE}'. Nothing was published."
    REMOTE_HEAD=$(git rev-parse "refs/remotes/${REMOTE}/main")

    if ! git show-ref --verify --quiet "refs/heads/${RELEASE_BRANCH}"; then
        echo "Creating '${RELEASE_BRANCH}' from ${REMOTE}/main..."
        git update-ref "refs/heads/${RELEASE_BRANCH}" "${REMOTE_HEAD}"
    elif git merge-base --is-ancestor "${REMOTE_HEAD}" "refs/heads/${RELEASE_BRANCH}"; then
        : # up to date, or ahead because an earlier push failed
    elif git merge-base --is-ancestor "refs/heads/${RELEASE_BRANCH}" "${REMOTE_HEAD}"; then
        echo "Updating '${RELEASE_BRANCH}' to ${REMOTE}/main (published from another machine)..."
        git update-ref "refs/heads/${RELEASE_BRANCH}" "${REMOTE_HEAD}"
    else
        die "'${RELEASE_BRANCH}' and '${REMOTE}/main' have diverged. Nothing was published. Compare them with: git log --oneline --graph ${RELEASE_BRANCH} ${REMOTE}/main"
    fi
fi

if git show-ref --verify --quiet "refs/heads/${RELEASE_BRANCH}"; then
    readonly PARENT_COMMIT=$(git rev-parse "${RELEASE_BRANCH}")
    readonly PARENT_TREE=$(git rev-parse "${RELEASE_BRANCH}^{tree}")

    if [[ "${SOURCE_TREE}" == "${PARENT_TREE}" ]]; then
        die "Tree for '${TAG}' is identical to the current ${RELEASE_BRANCH} head. Nothing to publish."
    fi

    readonly NEW_COMMIT=$(git commit-tree "${SOURCE_TREE}" \
        -p "${PARENT_COMMIT}" \
        -m "${SOURCE_MSG}")
else
    echo "Creating '${RELEASE_BRANCH}' branch (first release)..."
    readonly NEW_COMMIT=$(git commit-tree "${SOURCE_TREE}" \
        -m "${SOURCE_MSG}")
fi

# ── Update local branch ref (no checkout needed) ────────────────────

git update-ref "refs/heads/${RELEASE_BRANCH}" "${NEW_COMMIT}"

# ── Push to GitHub ───────────────────────────────────────────────────

echo "Pushing ${TAG} → ${REMOTE}/main ..."

# No force: the push must fail rather than rewrite the published history.
git push "${REMOTE}" "${RELEASE_BRANCH}:refs/heads/main"
git tag --force "github-${TAG}" "${NEW_COMMIT}"
git push "${REMOTE}" "github-${TAG}" --force

# ── Summary ──────────────────────────────────────────────────────────

cat <<EOF

✔ Published ${TAG} to ${REMOTE}
  Source commit : ${SOURCE_COMMIT:0:12}
  Release commit: ${NEW_COMMIT:0:12}
  Branch        : ${RELEASE_BRANCH} → ${REMOTE}/main
  Tag           : github-${TAG}
EOF
