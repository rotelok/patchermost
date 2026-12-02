# Mattermost Team Edition patches

Source patches for [Mattermost](https://github.com/mattermost/mattermost)
Team Edition, plus Linux scripts that clone the upstream source, apply the
patches, and build a server package.

This repository contains no Mattermost source code beyond what the patches
themselves change. It is not affiliated with or endorsed by Mattermost, Inc.

## Inspiration

This project is inspired by
[Mostlymatter](https://framagit.org/framasoft/framateam/mostlymatter/), the
fork of Mattermost "without users limit" maintained by
[Framasoft](https://framasoft.org/) for its Framateam service. Mostlymatter
publishes a full fork and ready-made binaries; this repository takes a lighter
approach: a few small patches applied to unmodified upstream releases, so you
can see exactly what changes and build it yourself. The user-limit patch
follows the same idea as Mostlymatter, and the Bleve restoration is an
addition of this project.

If you just want Mattermost without the user limit and do not need Bleve,
consider using Mostlymatter directly.

## Patches

| Patch | Applies to | What it does |
|---|---|---|
| [`strip_limits.patch`](patches/strip_limits.patch) | `release-11.10`, `v12.0.0`, `v12.1.1` | Raises the Team Edition user limits from 200 (soft) / 250 (hard) to 2000 / 2500 and makes `BUILD_ENTERPRISE` default to `false` |
| [`restore_bleve_11.10.patch`](patches/restore_bleve_11.10.patch) | `release-11.10` at `4d0de37039` | Restores Bleve search, which upstream removed |
| [`restore_bleve_12.0.patch`](patches/restore_bleve_12.0.patch) | tag `v12.0.0` (`1f5e0e9ba4`) | Bleve restoration ported to 12.0 |
| [`restore_bleve_12.1.patch`](patches/restore_bleve_12.1.patch) | tag `v12.1.1` (`e3b9a7f69a`) | Bleve restoration ported to 12.1 |

Each patch was checked with `git apply --check` against the ref listed above.
A patch is not expected to apply to any other release. If upstream has moved
on, `git apply` will refuse rather than produce a half-patched tree.

### About the Bleve restoration

Bleve was an experimental, embedded full-text search engine that Mattermost
removed in [mattermost/mattermost#33430](https://github.com/mattermost/mattermost/pull/33430).
These patches restore it, adapted to the current search-engine, job,
permission, API, and System Console interfaces:

- the `BleveSettings` configuration section;
- live indexing of posts, files, channels, and users, plus the
  `bleve_post_indexing` bulk indexing job;
- search and autocomplete routing through Bleve, with database search as the
  fallback;
- the `POST /api/v4/bleve/purge_indexes` endpoint;
- the **System Console > Experimental > Bleve** page and its permissions, with
  a migration that grants them to existing administrators.

Limitations:

- **Single process only.** Bleve keeps its index on the local filesystem and
  does not replicate it. Do not use it with more than one Mattermost
  application process, in a cluster, or in a high-availability setup.
- **Not available in FIPS builds.**
- **Experimental.** The database stays authoritative; the index is derived
  data that can be deleted and rebuilt at any time.

## Requirements

- Linux on x86-64 (arm64 is selectable, but untested)
- `git`, `make`, `tar`, `gzip`, `sha256sum`, and a C toolchain
  (on Debian/Ubuntu: `sudo apt install git make build-essential`)
- **Go** at the version named in `server/go.mod` of the release you build
  (Go 1.26.x for 12.1)
- **Node.js and npm** at the version in the release's `.nvmrc`
  (24.11.1 for 12.1). If [nvm](https://github.com/nvm-sh/nvm) is installed,
  the build script switches to that version automatically.
- Plenty of memory and disk: 8 GB of RAM and 15 GB of free space is a
  reasonable minimum. The webapp build uses the most memory.

## Quick start

```bash
git clone <this repository> mattermost-patches
cd mattermost-patches

# 1. Fetch the Mattermost source for the release (shallow clone into ./mattermost)
scripts/clone-mattermost.sh v12.1.1

# 2. Patch, build, and package
scripts/build.sh v12.1.1 bleve
```

The package is written to
`builds/mattermost-team-<version>-<commit>-linux-amd64.tar.gz`, with a
`.sha256` file next to it. It has the same layout as the official Mattermost
tarball, so the tarball installation steps in the
[Mattermost documentation](https://docs.mattermost.com/) apply.

## Scripts

### `scripts/clone-mattermost.sh [REF]`

Shallow-clones `https://github.com/mattermost/mattermost.git` at a tag or
branch into `./mattermost`. If the checkout already exists, it only fetches
`REF` into it; it never checks anything out or touches local changes.

| Variable | Default | Meaning |
|---|---|---|
| `MATTERMOST_DIR` | `./mattermost` | Checkout location |
| `MATTERMOST_REPO_URL` | upstream GitHub URL | Repository to clone, e.g. a mirror |
| `CLONE_DEPTH` | `1` | History depth; `0` fetches the full history |

### `scripts/build.sh [REF] [VARIANT]`

1. Refuses to run if the checkout has local changes (the
   `server/tmpprepackaged` plugin cache is ignored).
2. Checks out `REF` (detached HEAD) and applies the patch set.
3. Runs `npm ci` in `webapp/`, then `make build-client build-linux-<arch>` and
   `make package-linux-<arch>` in `server/`, with Enterprise and Docker
   disabled.
4. Moves the tarball to `builds/`, writes its checksum, and reverses the
   patches, which it also does if the build fails.

Variants:

| Variant | Patches applied |
|---|---|
| `stock` | none |
| `limits` (default) | `strip_limits.patch` |
| `bleve` | `strip_limits.patch` and `restore_bleve_<major>.<minor>.patch` for `REF` |

| Variable | Default | Meaning |
|---|---|---|
| `BUILD_REF` | `v12.1.1` | Same as the `REF` argument |
| `BUILD_VARIANT` | `limits` | Same as the `VARIANT` argument |
| `BUILD_PATCHES` | from the variant | Space-separated names under `patches/`; overrides the variant (empty = no patches) |
| `BUILD_VERSION` | `<REF>-<VARIANT>` | Version string embedded in the build |
| `BUILD_ARCH` | `amd64` | `amd64` or `arm64` |
| `MATTERMOST_DIR` | `./mattermost` | Source checkout |
| `OUTPUT_DIR` | `./builds` | Where packages are written |

Examples:

```bash
scripts/build.sh v12.1.1 limits
scripts/build.sh v12.0.0 bleve
scripts/clone-mattermost.sh release-11.10 && scripts/build.sh release-11.10 bleve
BUILD_PATCHES="restore_bleve_12.1.patch" scripts/build.sh v12.1.1 bleve-only
```

Note that `release-11.10` is a moving branch. The 11.10 Bleve patch was made
against commit `4d0de37039`; later commits on the branch may stop it from
applying.

## Applying the patches by hand

From a clean Mattermost checkout at the matching ref:

```bash
cd mattermost
git checkout --detach v12.1.1

# Check first, then apply
git apply --check ../patches/strip_limits.patch ../patches/restore_bleve_12.1.patch
git apply ../patches/strip_limits.patch ../patches/restore_bleve_12.1.patch
```

Then build as Mattermost documents for Team Edition, for example:

```bash
(cd webapp && npm ci)
cd server
make build-client build-linux-amd64 BUILD_ENTERPRISE=false MM_NO_DOCKER=true
make package-linux-amd64 BUILD_ENTERPRISE=false MM_NO_DOCKER=true
```

To undo the patches, reverse them in the opposite order:

```bash
git apply --reverse ../patches/restore_bleve_12.1.patch
git apply --reverse ../patches/strip_limits.patch
```

## Enabling Bleve

After deploying a `bleve` build:

1. Run exactly one Mattermost application process.
2. Back up the database and `config.json`.
3. Create a persistent index directory outside the Mattermost installation
   directory, owned by the Mattermost service account.
4. Enable indexing only:

   ```json
   "BleveSettings": {
       "IndexDir": "/var/lib/mattermost/bleve",
       "EnableIndexing": true,
       "EnableSearching": false,
       "EnableAutocomplete": false,
       "BatchSize": 10000
   }
   ```

5. In **System Console > Experimental > Bleve**, select **Index Now** and wait
   for the job to finish.
6. Check search results for posts, files, private channels, direct messages,
   hashtags, date filters, users, and channel autocomplete, ideally in a
   staging environment first.
7. Turn on `EnableSearching`, then `EnableAutocomplete`.
8. **System Console > Environment > Database** should now report `bleve` as
   the active search backend.

Configuration rules: indexing needs a non-empty `IndexDir`, searching and
autocomplete need indexing, and `BatchSize` must be greater than zero.

To roll back, turn off `EnableSearching` and `EnableAutocomplete`; search falls
back to the database immediately. Then turn off `EnableIndexing`. Once you are
sure, the index can be purged from the same System Console page or deleted.

## License

This project, including the scripts and patches, is licensed under the
[GNU Affero General Public License v3.0](LICENSE).

The patches modify Mattermost source code, which is licensed under the terms
in the
[Mattermost license](https://github.com/mattermost/mattermost/blob/master/LICENSE.txt)
(AGPL-3.0 for most of the server, Apache-2.0 for `webapp/`, `server/public/`,
`server/i18n/`, and `server/templates/`). Packages you build from patched
source are your own builds, not official Mattermost releases. "Mattermost" is
a trademark of Mattermost, Inc.
