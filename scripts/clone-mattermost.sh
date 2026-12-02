#!/usr/bin/env bash
# Clone (or update) the Mattermost source at a given tag or branch.
#
# Usage:
#   scripts/clone-mattermost.sh [REF]
#
# Arguments:
#   REF  Mattermost tag or branch to fetch (default: v12.1.1).
#        Examples: v12.1.1, v12.0.0, release-11.10
#
# Environment:
#   MATTERMOST_DIR       Checkout location (default: <project>/mattermost)
#   MATTERMOST_REPO_URL  Repository URL
#                        (default: https://github.com/mattermost/mattermost.git)
#   CLONE_DEPTH          History depth to fetch; 0 fetches full history
#                        (default: 1, which is enough to build)
#
# An existing checkout is reused: REF is fetched into it, but nothing is
# checked out and no local changes are touched. scripts/build.sh checks out
# the ref itself.

set -Eeuo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly PROJECT_DIR
readonly REF="${1:-${BUILD_REF:-v12.1.1}}"
readonly REPO_DIR="${MATTERMOST_DIR:-${PROJECT_DIR}/mattermost}"
readonly REPO_URL="${MATTERMOST_REPO_URL:-https://github.com/mattermost/mattermost.git}"
readonly CLONE_DEPTH="${CLONE_DEPTH:-1}"

die() {
	echo "error: $*" >&2
	exit 1
}

usage() {
	sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"
}

if [[ "${REF}" == "-h" || "${REF}" == "--help" ]]; then
	usage
	exit 0
fi
(($# <= 1)) || die "too many arguments; see --help"
command -v git > /dev/null || die "git is required"
[[ "${CLONE_DEPTH}" =~ ^[0-9]+$ ]] || die "CLONE_DEPTH must be a non-negative integer"

depth_args=()
((CLONE_DEPTH > 0)) && depth_args=(--depth "${CLONE_DEPTH}")

# Work out whether REF is a tag or a branch so it is stored under the
# matching local name.
remote_refs="$(git ls-remote --tags --heads "${REPO_URL}" "refs/tags/${REF}" "refs/heads/${REF}")" ||
	die "cannot reach ${REPO_URL}"
remote_names="$(cut -f2 <<< "${remote_refs}")"
if grep -qxF "refs/tags/${REF}" <<< "${remote_names}"; then
	refspec="+refs/tags/${REF}:refs/tags/${REF}"
elif grep -qxF "refs/heads/${REF}" <<< "${remote_names}"; then
	refspec="+refs/heads/${REF}:refs/remotes/origin/${REF}"
else
	die "${REF} is neither a tag nor a branch of ${REPO_URL}"
fi

if [[ -e "${REPO_DIR}" ]]; then
	git -C "${REPO_DIR}" rev-parse --git-dir > /dev/null 2>&1 ||
		die "${REPO_DIR} exists but is not a Git checkout"
	# Never turn an existing full clone into a shallow one.
	[[ "$(git -C "${REPO_DIR}" rev-parse --is-shallow-repository)" == true ]] || depth_args=()
	echo "Fetching ${REF} into ${REPO_DIR}"
	git -C "${REPO_DIR}" fetch --no-tags "${depth_args[@]}" "${REPO_URL}" "${refspec}"
else
	echo "Cloning ${REPO_URL} @ ${REF} into ${REPO_DIR}"
	git clone --no-tags --single-branch --branch "${REF}" "${depth_args[@]}" -- "${REPO_URL}" "${REPO_DIR}"
	# A clone of a tag does not record the tag itself; store it so the build
	# script can resolve REF by name.
	git -C "${REPO_DIR}" fetch --no-tags "${depth_args[@]}" origin "${refspec}"
fi

echo "Ready: ${REPO_DIR} has ${REF} ($(git -C "${REPO_DIR}" rev-parse --short "${refspec##*:}^{commit}"))"
echo "Next:  scripts/build.sh ${REF} [stock|limits|bleve]"
