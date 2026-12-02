#!/usr/bin/env bash
# Patch and build a Mattermost Team Edition server package for Linux.
#
# Usage:
#   scripts/build.sh [REF] [VARIANT]
#
# Arguments (each may also be given through the environment variable named):
#   REF      BUILD_REF      Mattermost tag or branch (default: v12.1.1)
#   VARIANT  BUILD_VARIANT  Patch set and version label (default: limits):
#                             stock   no patches
#                             limits  strip_limits.patch
#                             bleve   strip_limits.patch +
#                                     restore_bleve_<major>.<minor>.patch
#                           Any other label requires BUILD_PATCHES.
#
# Environment:
#   BUILD_PATCHES   Space-separated file names under patches/; replaces the
#                   variant's patch set (set it empty to apply no patches)
#   BUILD_VERSION   Version string embedded in the build
#                   (default: <REF without leading v or release->-<VARIANT>)
#   BUILD_ARCH      amd64 or arm64 (default: amd64)
#   MATTERMOST_DIR  Source checkout (default: <project>/mattermost)
#   OUTPUT_DIR      Where the archive is written (default: <project>/builds)
#
# Examples:
#   scripts/build.sh                     # v12.1.1, limits
#   scripts/build.sh v12.1.1 bleve
#   scripts/build.sh release-11.10 stock
#
# The checkout must be clean apart from server/tmpprepackaged (the plugin
# download cache). It is left detached at REF, and the patches are reversed
# when the script exits, whether or not the build succeeded.

set -Eeuo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly PROJECT_DIR

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
	sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"
	exit 0
fi

die() {
	echo "error: $*" >&2
	exit 1
}

(($# <= 2)) || die "too many arguments; see --help"
readonly BUILD_REF="${1:-${BUILD_REF:-v12.1.1}}"
readonly BUILD_VARIANT="${2:-${BUILD_VARIANT:-limits}}"
ref_label="${BUILD_REF#v}"
ref_label="${ref_label#release-}"
readonly BUILD_VERSION="${BUILD_VERSION:-${ref_label//\//-}-${BUILD_VARIANT}}"
readonly BUILD_ARCH="${BUILD_ARCH:-amd64}"
# The build changes directory, so make every path absolute.
REPO_DIR="$(realpath -m -- "${MATTERMOST_DIR:-${PROJECT_DIR}/mattermost}")"
readonly REPO_DIR
readonly SERVER_DIR="${REPO_DIR}/server"
readonly PATCH_DIR="${PROJECT_DIR}/patches"
OUTPUT_DIR="$(realpath -m -- "${OUTPUT_DIR:-${PROJECT_DIR}/builds}")"
readonly OUTPUT_DIR

[[ "${BUILD_ARCH}" == amd64 || "${BUILD_ARCH}" == arm64 ]] ||
	die "BUILD_ARCH must be amd64 or arm64"

if [[ -v BUILD_PATCHES ]]; then
	read -r -a PATCHES <<< "${BUILD_PATCHES}"
else
	case "${BUILD_VARIANT}" in
		stock) PATCHES=() ;;
		limits) PATCHES=(strip_limits.patch) ;;
		bleve)
			[[ "${BUILD_REF}" =~ ^(v|release-)?([0-9]+\.[0-9]+)(\.|$) ]] ||
				die "cannot derive the Bleve patch from ref ${BUILD_REF}; set BUILD_PATCHES"
			PATCHES=(strip_limits.patch "restore_bleve_${BASH_REMATCH[2]}.patch")
			;;
		*) die "unknown variant ${BUILD_VARIANT}; set BUILD_PATCHES" ;;
	esac
fi
readonly PATCHES

# --- Prerequisites ---------------------------------------------------------

command -v git > /dev/null || die "git is required"
git -C "${REPO_DIR}" rev-parse --git-dir > /dev/null 2>&1 ||
	die "${REPO_DIR} is not a Git checkout; run scripts/clone-mattermost.sh ${BUILD_REF}"
for patch in "${PATCHES[@]}"; do
	[[ -f "${PATCH_DIR}/${patch}" ]] || die "patch not found: ${PATCH_DIR}/${patch}"
done

# Prefer a remote-tracking branch, so a stale local branch is not built.
if git -C "${REPO_DIR}" rev-parse --verify --quiet "refs/remotes/origin/${BUILD_REF}^{commit}" > /dev/null; then
	build_commit="refs/remotes/origin/${BUILD_REF}"
elif git -C "${REPO_DIR}" rev-parse --verify --quiet "${BUILD_REF}^{commit}" > /dev/null; then
	build_commit="${BUILD_REF}"
else
	die "unknown ref ${BUILD_REF}; run scripts/clone-mattermost.sh ${BUILD_REF}"
fi
BUILD_HASH="$(git -C "${REPO_DIR}" rev-parse --short "${build_commit}^{commit}")"
readonly BUILD_HASH
readonly ARCHIVE="${OUTPUT_DIR}/mattermost-team-${BUILD_VERSION}-${BUILD_HASH}-linux-${BUILD_ARCH}.tar.gz"
[[ ! -e "${ARCHIVE}" ]] || die "output already exists: ${ARCHIVE}"

if [[ -n "$(git -C "${REPO_DIR}" status --porcelain -- . ':!server/tmpprepackaged')" ]]; then
	git -C "${REPO_DIR}" status --short -- . ':!server/tmpprepackaged' >&2
	die "${REPO_DIR} has local changes; stash or remove them first"
fi

git -C "${REPO_DIR}" checkout --quiet --detach "${build_commit}"

# Use the Node.js version pinned by the checkout when nvm is available.
nvm_sh="${NVM_DIR:-${HOME}/.nvm}/nvm.sh"
if [[ -f "${REPO_DIR}/.nvmrc" && -s "${nvm_sh}" ]]; then
	node_version="$(< "${REPO_DIR}/.nvmrc")"
	set +u
	# shellcheck source=/dev/null
	. "${nvm_sh}"
	nvm use "${node_version}" > /dev/null || die "run: nvm install ${node_version}"
	set -u
fi

for tool in go make node npm tar sha256sum; do
	command -v "${tool}" > /dev/null || die "${tool} is required"
done

if [[ -f "${REPO_DIR}/.nvmrc" ]]; then
	want_node="$(< "${REPO_DIR}/.nvmrc")"
	have_node="$(node --version)"
	[[ "${have_node#v}" == "${want_node#v}"* ]] ||
		echo "warning: Node.js ${have_node} found, the checkout expects ${want_node}" >&2
fi
want_go="$(awk '$1 == "go" { print $2; exit }' "${SERVER_DIR}/go.mod")"
echo "Go:      $(go env GOVERSION) (go.mod requires go ${want_go})"
echo "Node:    $(node --version)"
echo "Source:  ${REPO_DIR} @ ${BUILD_REF} (${BUILD_HASH})"
echo "Version: ${BUILD_VERSION}"
echo "Patches: ${PATCHES[*]:-none}"
echo "Output:  ${ARCHIVE}"

# --- Patch -----------------------------------------------------------------

applied=()
revert_patches() {
	local i
	for ((i = ${#applied[@]} - 1; i >= 0; i--)); do
		git -C "${REPO_DIR}" apply --reverse "${PATCH_DIR}/${applied[i]}" ||
			echo "warning: could not reverse ${applied[i]}" >&2
	done
}
trap revert_patches EXIT

for patch in "${PATCHES[@]}"; do
	git -C "${REPO_DIR}" apply --check "${PATCH_DIR}/${patch}" ||
		die "${patch} does not apply to ${BUILD_REF}"
	git -C "${REPO_DIR}" apply "${PATCH_DIR}/${patch}"
	applied+=("${patch}")
done

# --- Build -----------------------------------------------------------------

mkdir -p "${OUTPUT_DIR}"
export NODE_OPTIONS="${NODE_OPTIONS:---max-old-space-size=3072}"

# Reinstall from the lockfile: npm install keeps stale git dependencies left
# by builds of other refs.
(cd "${REPO_DIR}/webapp" && npm ci)

make_env=(
	BUILD_NUMBER="${BUILD_VERSION}"
	BUILD_ENTERPRISE=false
	MM_NO_DOCKER=true
	ENABLED_DOCKER_SERVICES=false
)
cd "${SERVER_DIR}"
env "${make_env[@]}" make build-client "build-linux-${BUILD_ARCH}"
env "${make_env[@]}" make "package-linux-${BUILD_ARCH}"

mv -- "${SERVER_DIR}/dist/mattermost-team-linux-${BUILD_ARCH}.tar.gz" "${ARCHIVE}"
(cd "${OUTPUT_DIR}" && sha256sum -- "$(basename -- "${ARCHIVE}")" > "$(basename -- "${ARCHIVE}").sha256")
echo "Built ${ARCHIVE}"
