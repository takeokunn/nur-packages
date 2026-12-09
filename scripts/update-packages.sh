#!/usr/bin/env bash
set -euo pipefail

# Update all packages in this NUR repository using nix-update
# Requires: nix-update from nixpkgs
#
# For packages without public repositories (e.g., npm-only packages),
# custom update functions are used instead of nix-update.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

# npm packages that need custom update logic
# Format: "nix-pkg-name:npm-package-name"
NPM_PACKAGES=(
    "z_ai-coding-helper:@z_ai/coding-helper"
)

# npm packages distributed as platform-specific prebuilt binaries
# Format: "nix-pkg-name:npm-package-name:npm-suffix1/nix-system1,npm-suffix2/nix-system2,..."
NPM_PLATFORM_BINARY_PACKAGES=(
    "oh-my-openagent:oh-my-opencode:darwin-arm64/aarch64-darwin,linux-x64/x86_64-linux"
)

# GitHub release assets built per platform, followed through a moving tag rather than the newest
# release: the version becomes the v<version> release tag on the commit that tag points at.
# Asset URLs must contain the asset suffix on the line before their hash.
# Format: "nix-pkg-name:owner/repo:moving-tag:asset-suffix1/nix-system1,asset-suffix2/nix-system2,..."
GITHUB_TAG_BINARY_PACKAGES=(
    "gbrain:garrytan/gbrain:stable:darwin-arm64/aarch64-darwin,linux-x64/x86_64-linux"
)

# GitHub packages with unstable versions (commit-based)
# Format: "nix-pkg-name:owner/repo:branch"
GITHUB_UNSTABLE_PACKAGES=(
    # Emacs packages
    "emacs-arto:arto-app/arto.el:main"
    "emacs-consult-tramp:Ladicle/consult-tramp:main"
    "emacs-explain-pause-mode:lastquestion/explain-pause-mode:master"
    "emacs-fish-repl:takeokunn/fish-repl.el:main"
    "emacs-mu4e-dashboard:rougier/mu4e-dashboard:main"
    "emacs-ob-fish:takeokunn/ob-fish:main"
    "emacs-ob-phpstan:emacs-php/ob-phpstan:main"
    "emacs-ob-racket:hasu/emacs-ob-racket:master"
    "emacs-ob-treesitter:takeokunn/ob-treesitter:main"
    "emacs-org-volume:akirak/org-volume:master"
    "emacs-ox-hatena:zonkyy/ox-hatena:master"
    "emacs-php-doc-block:moskalyovd/emacs-php-doc-block:master"
    "emacs-rainbow-csv:emacs-vs/rainbow-csv:master"
    "emacs-sudden-death:yewton/sudden-death.el:master"
    "emacs-systemd-mode:holomorph/systemd-mode:master"
    "emacs-typst-mode:Ziqi-Yang/typst-mode.el:main"
    "emacs-web-php-blade-mode:takeokunn/web-php-blade-mode:main"
    "emacs-warm-mode:smallwat3r/emacs-warm-mode:main"
    "emacs-zalgo-mode:nehrbash/zalgo-mode:main"
    # Fish packages
    "dracula-fish:dracula/fish:master"
    "fish-artisan-completion:adriaanzon/fish-artisan-completion:master"
    "fish-by-binds-yourself:atusy/by-binds-yourself:main"
    "fish-dart-completions:takeokunn/fish-dart-completions:main"
    "fish-ghq:decors/fish-ghq:master"
    "fish-nix-completions:kidonng/nix-completions.fish:master"
    "fish-nix-env:lilyball/nix-env.fish:master"
    # Theme packages
    "dracula-tig:dracula/tig:master"
    "dracula-sublime:dracula/sublime:master"
    "sublime-gleam:molnarmark/sublime-gleam:main"
    "sublime-justfile:nk9/just_sublime:main"
    # Vim packages
    "nvim-aibo:lambdalisue/nvim-aibo:main"
    "vim-skkeleton:vim-skk/skkeleton:main"
    "vim-skkeleton-azik:kei-s16/skkeleton-azik-kanatable:main"
    "vimdoc-ja:vim-jp/vimdoc-ja:master"
)

# Packages whose upstream repo publishes non-release tags (e.g. benchmark/CI
# snapshot tags) alongside real releases. nix-update's default tag picker treats
# any tag as a candidate, so without a regex restricting it to real semver
# releases it can pick up one of these and set version/rev to garbage.
# Format: "nix-pkg-name:version-regex"
VERSION_REGEX_PACKAGES=(
    "kakehashi:^v(\d+\.\d+\.\d+)$" # atusy/kakehashi also tags ad-hoc "benchmark/..." snapshots
    "open-design:^open-design-v(\d+\.\d+\.\d+)$" # nexu-io/open-design also tags "pr-N-verification-assets"
)

# Packages to skip in automated updates (require manual update or have special build complexity)
# Format: "nix-pkg-name"
SKIP_PACKAGES=(
    "lms"      # buildNpmPackage from GitHub with non-standard tags; update manually
    "lmstudio" # binary-only; no parseable release source
    "arto"     # multi-hash package (source + cargoArtifacts + pnpmDeps); update manually
    "devenv"   # multi-hash package (src + cargoHash + devenvNixSrc); nix-update can't handle devenvNixRev bump
    "tmux-dart" # multi-hash package (src + cargoHash on a nested let-bound binary); nix-update bumps src hash but not the nested cargoHash, breaking the build (already happened for v0.1.2 and v0.1.4)
    "swift-argument-parser" # source-only fetchFromGitHub; no pname for nix-update
    "swift-testing"         # source-only fetchFromGitHub; no pname for nix-update
    "swift-syntax"          # source-only fetchFromGitHub; no pname for nix-update
)

# --- GitHub API helper ---

# Authenticated GitHub API call.
# Priority: gh CLI (handles auth automatically) > GITHUB_TOKEN env var > unauthenticated.
# Unauthenticated calls are limited to 60/hour; authenticated calls get 5000/hour.
github_api() {
    local path="$1"
    if command -v gh >/dev/null 2>&1; then
        gh api "$path"
    elif [[ -n "${GITHUB_TOKEN:-}" ]]; then
        curl -sf -H "Authorization: token ${GITHUB_TOKEN}" "https://api.github.com/${path}"
    else
        curl -sf "https://api.github.com/${path}"
    fi
}

# --- Prerequisite check ---

check_prerequisites() {
    if ! command -v nix-update >/dev/null 2>&1; then
        echo "ERROR: nix-update is not installed" >&2
        echo "Install with: nix-shell -p nix-update" >&2
        exit 1
    fi
}

# --- Package list helpers ---

is_skip_package() {
    local pkg="$1"
    for entry in "${SKIP_PACKAGES[@]}"; do
        [[ "$entry" == "$pkg" ]] && return 0
    done
    return 1
}

is_npm_package() {
    local pkg="$1"
    for entry in "${NPM_PACKAGES[@]}"; do
        [[ "${entry%%:*}" == "$pkg" ]] && return 0
    done
    return 1
}

get_npm_name() {
    local pkg="$1"
    for entry in "${NPM_PACKAGES[@]}"; do
        if [[ "${entry%%:*}" == "$pkg" ]]; then
            echo "${entry#*:}"
            return 0
        fi
    done
    return 1
}

is_npm_platform_binary_package() {
    local pkg="$1"
    for entry in "${NPM_PLATFORM_BINARY_PACKAGES[@]}"; do
        [[ "${entry%%:*}" == "$pkg" ]] && return 0
    done
    return 1
}

get_npm_platform_binary_info() {
    local pkg="$1"
    for entry in "${NPM_PLATFORM_BINARY_PACKAGES[@]}"; do
        if [[ "${entry%%:*}" == "$pkg" ]]; then
            echo "${entry#*:}"
            return 0
        fi
    done
    return 1
}

get_version_regex() {
    local pkg="$1"
    for entry in "${VERSION_REGEX_PACKAGES[@]}"; do
        if [[ "${entry%%:*}" == "$pkg" ]]; then
            echo "${entry#*:}"
            return 0
        fi
    done
    return 1
}

is_github_unstable_package() {
    local pkg="$1"
    for entry in "${GITHUB_UNSTABLE_PACKAGES[@]}"; do
        [[ "${entry%%:*}" == "$pkg" ]] && return 0
    done
    return 1
}

get_github_unstable_info() {
    local pkg="$1"
    for entry in "${GITHUB_UNSTABLE_PACKAGES[@]}"; do
        if [[ "${entry%%:*}" == "$pkg" ]]; then
            echo "${entry#*:}"
            return 0
        fi
    done
    return 1
}

is_github_tag_binary_package() {
    local pkg="$1"
    for entry in "${GITHUB_TAG_BINARY_PACKAGES[@]}"; do
        [[ "${entry%%:*}" == "$pkg" ]] && return 0
    done
    return 1
}

get_github_tag_binary_info() {
    local pkg="$1"
    for entry in "${GITHUB_TAG_BINARY_PACKAGES[@]}"; do
        if [[ "${entry%%:*}" == "$pkg" ]]; then
            echo "${entry#*:}"
            return 0
        fi
    done
    return 1
}

# --- Update functions ---

# Update a commit-pinned GitHub package to the latest commit on its branch
update_github_unstable_package() {
    local nix_pkg="$1"
    local info
    info=$(get_github_unstable_info "$nix_pkg")
    local owner_repo="${info%:*}"
    local owner="${owner_repo%%/*}"
    local repo="${owner_repo#*/}"
    local branch="${info##*:}"
    local default_nix="$REPO_ROOT/pkgs/$nix_pkg/default.nix"

    echo "Updating GitHub unstable package: $nix_pkg ($owner/$repo@$branch)"

    if [[ ! -f "$default_nix" ]]; then
        echo "  [ERROR] $default_nix not found"
        return 2
    fi

    local commit_info
    commit_info=$(github_api "repos/${owner}/${repo}/commits/${branch}")
    if [[ -z "$commit_info" ]]; then
        echo "  [ERROR] Could not fetch latest commit from GitHub"
        return 2
    fi

    local latest_sha
    latest_sha=$(echo "$commit_info" | jq -r '.sha')
    local commit_date
    commit_date=$(echo "$commit_info" | jq -r '.commit.committer.date' | perl -pe 's/T.*//')
    if [[ -z "$latest_sha" || "$latest_sha" == "null" ]]; then
        echo "  [ERROR] Could not extract commit SHA"
        return 2
    fi
    echo "  Latest commit: $latest_sha ($commit_date)"

    local current_rev
    current_rev=$(perl -ne 'print $1 if /^\s*rev\s*=\s*"([^"]+)"/' "$default_nix")
    if [[ -z "$current_rev" ]]; then
        echo "  [ERROR] Could not extract current rev"
        return 2
    fi
    echo "  Current rev: $current_rev"

    if [[ "$current_rev" == "$latest_sha" ]]; then
        echo "  [SKIP] Already at latest commit"
        return 1
    fi

    echo "  Updating $current_rev -> $latest_sha"
    echo "  Calculating hash..."

    local prefetch_result
    if command -v nix-prefetch-github >/dev/null 2>&1; then
        prefetch_result=$(nix-prefetch-github "$owner" "$repo" --rev "$latest_sha" 2>/dev/null)
    else
        prefetch_result=$(nix shell nixpkgs#nix-prefetch-github -c nix-prefetch-github "$owner" "$repo" --rev "$latest_sha" 2>/dev/null)
    fi

    local new_hash
    new_hash=$(echo "$prefetch_result" | jq -r '.hash // .sha256')
    if [[ -z "$new_hash" || "$new_hash" == "null" ]]; then
        echo "  [ERROR] Failed to calculate hash"
        return 2
    fi
    echo "  New hash: $new_hash"

    local new_version="unstable-${commit_date}"

    # Validate inputs before using in perl substitutions
    if [[ ! "$latest_sha" =~ ^[0-9a-f]{40}$ ]]; then
        echo "  [ERROR] Invalid commit SHA format: $latest_sha"
        return 2
    fi
    if [[ ! "$new_hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
        echo "  [ERROR] Invalid hash format: $new_hash"
        return 2
    fi
    if [[ ! "$new_version" =~ ^unstable-[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        echo "  [ERROR] Invalid version format: $new_version"
        return 2
    fi

    echo "  Updating default.nix..."
    perl -pi -e "s|version = \"[^\"]+\"|version = \"${new_version}\"|" "$default_nix"
    perl -pi -e "s|rev = \"[^\"]+\"|rev = \"${latest_sha}\"|" "$default_nix"
    perl -pi -e "s|hash = \"sha256-[^\"]+\"|hash = \"${new_hash}\"|" "$default_nix"

    echo "  [OK] $nix_pkg updated to $new_version ($latest_sha)"
    return 0
}

# Update an npm registry package to the latest published version
update_npm_package() {
    local nix_pkg="$1"
    local npm_pkg
    npm_pkg=$(get_npm_name "$nix_pkg")
    local pkg_dir="$REPO_ROOT/pkgs/$nix_pkg"
    local default_nix="$pkg_dir/default.nix"

    echo "Updating npm package: $nix_pkg ($npm_pkg)"

    if [[ ! -f "$default_nix" ]]; then
        echo "  [ERROR] $default_nix not found"
        return 2
    fi

    local current_version
    current_version=$(perl -ne 'print $1 if /^\s*version\s*=\s*"([^"]+)"/' "$default_nix")
    if [[ -z "$current_version" ]]; then
        echo "  [ERROR] Could not extract current version"
        return 2
    fi
    echo "  Current version: $current_version"

    local latest_version
    latest_version=$(curl -sf "https://registry.npmjs.org/${npm_pkg}" | jq -r '.["dist-tags"].latest' 2>/dev/null)
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        echo "  [ERROR] Could not fetch latest version from npm"
        return 2
    fi
    echo "  Latest version: $latest_version"

    if [[ "$current_version" == "$latest_version" ]]; then
        echo "  [SKIP] Already at latest version"
        return 1
    fi

    echo "  Updating $current_version -> $latest_version"

    local tmp_dir
    tmp_dir=$(mktemp -d)
    trap "rm -rf '$tmp_dir'" RETURN

    local tarball_url="https://registry.npmjs.org/${npm_pkg}/-/$(basename "$npm_pkg")-${latest_version}.tgz"
    echo "  Downloading tarball..."
    if ! curl -sfL "$tarball_url" -o "$tmp_dir/package.tgz"; then
        echo "  [ERROR] Failed to download tarball"
        return 2
    fi

    echo "  Calculating tarball hash..."
    local tarball_hash
    tarball_hash=$(nix store prefetch-file --json "file://$tmp_dir/package.tgz" 2>/dev/null | jq -r '.hash')
    if [[ -z "$tarball_hash" || "$tarball_hash" == "null" ]]; then
        tarball_hash=$(nix-prefetch-url "file://$tmp_dir/package.tgz" 2>/dev/null)
        tarball_hash=$(nix hash convert --hash-algo sha256 --to sri "$tarball_hash")
    fi
    echo "  Tarball hash: $tarball_hash"

    echo "  Generating package-lock.json..."
    tar xzf "$tmp_dir/package.tgz" -C "$tmp_dir"
    jq 'del(.devDependencies)' "$tmp_dir/package/package.json" > "$tmp_dir/package/package.json.tmp"
    mv "$tmp_dir/package/package.json.tmp" "$tmp_dir/package/package.json"

    if command -v npm >/dev/null 2>&1; then
        (cd "$tmp_dir/package" && npm install --package-lock-only --omit=dev --ignore-scripts 2>/dev/null)
    else
        nix shell nixpkgs#nodejs_22 -c npm install --prefix "$tmp_dir/package" --package-lock-only --omit=dev --ignore-scripts 2>/dev/null
    fi

    if [[ ! -f "$tmp_dir/package/package-lock.json" ]]; then
        echo "  [ERROR] Failed to generate package-lock.json"
        return 2
    fi

    echo "  Calculating npmDepsHash..."
    local npm_deps_hash
    npm_deps_hash=$(nix shell nixpkgs#prefetch-npm-deps -c prefetch-npm-deps "$tmp_dir/package/package-lock.json" 2>&1 | tail -1)
    if [[ -z "$npm_deps_hash" ]]; then
        echo "  [ERROR] Failed to calculate npmDepsHash"
        return 2
    fi
    echo "  npmDepsHash: $npm_deps_hash"

    # Validate inputs before using in perl substitutions
    if [[ ! "$latest_version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?([.+-][A-Za-z0-9._+-]*)?$ ]]; then
        echo "  [ERROR] Invalid npm version format: $latest_version"
        return 2
    fi
    if [[ ! "$tarball_hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
        echo "  [ERROR] Invalid tarball hash format: $tarball_hash"
        return 2
    fi
    if [[ ! "$npm_deps_hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
        echo "  [ERROR] Invalid npmDepsHash format: $npm_deps_hash"
        return 2
    fi

    echo "  Updating default.nix..."
    perl -pi -e "s/version = \"[^\"]+\"/version = \"$latest_version\"/" "$default_nix"
    perl -pi -e "s|hash = \"sha256-[^\"]+\"|hash = \"$tarball_hash\"|" "$default_nix"
    perl -pi -e "s|npmDepsHash = \"sha256-[^\"]+\"|npmDepsHash = \"$npm_deps_hash\"|" "$default_nix"
    cp "$tmp_dir/package/package-lock.json" "$pkg_dir/package-lock.json"

    echo "  [OK] $nix_pkg updated to $latest_version"
    return 0
}

# Update an npm package that distributes platform-specific prebuilt binaries
# Each platform has its own tarball and hash in the Nix derivation.
update_npm_platform_binary_package() {
    local nix_pkg="$1"
    local info
    info=$(get_npm_platform_binary_info "$nix_pkg")
    local npm_pkg="${info%%:*}"
    local platforms_str="${info#*:}"
    local default_nix="$REPO_ROOT/pkgs/$nix_pkg/default.nix"

    echo "Updating npm platform binary package: $nix_pkg ($npm_pkg)"

    if [[ ! -f "$default_nix" ]]; then
        echo "  [ERROR] $default_nix not found"
        return 2
    fi

    local current_version
    current_version=$(perl -ne 'print $1 if /^\s*version\s*=\s*"([^"]+)"/' "$default_nix")
    if [[ -z "$current_version" ]]; then
        echo "  [ERROR] Could not extract current version"
        return 2
    fi
    echo "  Current version: $current_version"

    local latest_version
    latest_version=$(curl -sf "https://registry.npmjs.org/${npm_pkg}" | jq -r '.["dist-tags"].latest' 2>/dev/null)
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        echo "  [ERROR] Could not fetch latest version from npm"
        return 2
    fi
    echo "  Latest version: $latest_version"

    if [[ "$current_version" == "$latest_version" ]]; then
        echo "  [SKIP] Already at latest version"
        return 1
    fi

    echo "  Updating $current_version -> $latest_version"

    # Validate version format
    if [[ ! "$latest_version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?([.+-][A-Za-z0-9._+-]*)?$ ]]; then
        echo "  [ERROR] Invalid npm version format: $latest_version"
        return 2
    fi

    # Update each platform's hash using slurp-mode perl to do cross-line matching
    IFS=',' read -ra platform_pairs <<< "$platforms_str"
    for pair in "${platform_pairs[@]}"; do
        local npm_suffix="${pair%%/*}"
        local nix_system="${pair#*/}"
        local platform_npm_pkg="${npm_pkg}-${npm_suffix}"
        local tarball_url="https://registry.npmjs.org/${platform_npm_pkg}/-/${platform_npm_pkg}-${latest_version}.tgz"

        echo "  Platform: $nix_system ($npm_suffix)"
        echo "    Fetching hash for $tarball_url ..."

        local raw_hash
        raw_hash=$(nix-prefetch-url "$tarball_url" --type sha256 2>/dev/null)
        if [[ -z "$raw_hash" ]]; then
            echo "    [ERROR] Failed to prefetch $tarball_url"
            return 2
        fi

        local new_hash
        new_hash=$(nix hash convert --hash-algo sha256 --to sri "$raw_hash")
        if [[ ! "$new_hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
            echo "    [ERROR] Invalid hash format: $new_hash"
            return 2
        fi
        echo "    New hash: $new_hash"

        # Replace the hash that immediately follows the line containing the platform suffix URL.
        # Uses perl -0777 (slurp mode) for cross-line regex matching.
        PLATFORM_SUFFIX="$npm_suffix" NEW_HASH="$new_hash" \
            perl -0777 -pi -e '
                my $suffix = $ENV{PLATFORM_SUFFIX};
                my $hash   = $ENV{NEW_HASH};
                s|(\Q$suffix\E[^\n]*\n\s*hash\s*=\s*")[^"]+"|${1}${hash}"|;
            ' "$default_nix"
    done

    # Update the version field
    perl -pi -e "s/version = \"[^\"]+\"/version = \"${latest_version}\"/" "$default_nix"

    echo "  [OK] $nix_pkg updated to $latest_version"
    return 0
}

# Update a versioned package using nix-update
update_package() {
    local pkg="$1"
    echo "Updating: $pkg"

    local version_regex
    local -a extra_args=()
    if version_regex=$(get_version_regex "$pkg"); then
        extra_args+=(--version-regex "$version_regex")
    fi

    if nix-update -f "$REPO_ROOT/default.nix" "${extra_args[@]}" "$pkg" 2>&1; then
        echo "  [OK] $pkg updated successfully"
        return 0
    else
        echo "  [SKIP] $pkg - no updates or error"
        return 1
    fi
}

# Update a GitHub release binary package to the release its moving tag points at. Every asset hash is
# fetched before default.nix is touched, so a failed download leaves the file unchanged.
update_github_tag_binary_package() {
    local nix_pkg="$1"
    local info
    info=$(get_github_tag_binary_info "$nix_pkg")
    local repo_slug="${info%%:*}"
    local rest="${info#*:}"
    local moving_tag="${rest%%:*}"
    local platforms_str="${rest#*:}"
    local default_nix="$REPO_ROOT/pkgs/$nix_pkg/default.nix"

    echo "Updating GitHub tag binary package: $nix_pkg ($repo_slug@$moving_tag)"

    if [[ ! -f "$default_nix" ]]; then
        echo "  [ERROR] $default_nix not found"
        return 2
    fi

    local current_version
    current_version=$(perl -ne 'print $1 if /^\s*version\s*=\s*"([^"]+)"/' "$default_nix")
    if [[ -z "$current_version" ]]; then
        echo "  [ERROR] Could not extract current version"
        return 2
    fi
    echo "  Current version: $current_version"

    # An annotated tag lists its commit on a peeled "^{}" line; a lightweight tag lists it directly.
    # ls-remote patterns match whole refs, so the peeled form needs its own pattern.
    local refs
    if ! refs=$(git ls-remote --tags "https://github.com/${repo_slug}" \
        "refs/tags/${moving_tag}" "refs/tags/${moving_tag}^{}" "refs/tags/v*"); then
        echo "  [ERROR] Could not list tags of $repo_slug"
        return 2
    fi

    local target_commit
    target_commit=$(MOVING_TAG="$moving_tag" perl -ane '
        my ($sha, $ref) = @F;
        $peeled = $sha if $ref eq "refs/tags/$ENV{MOVING_TAG}^{}";
        $plain = $sha if $ref eq "refs/tags/$ENV{MOVING_TAG}";
        END { print $peeled // $plain // "" }
    ' <<< "$refs")
    if [[ -z "$target_commit" ]]; then
        echo "  [ERROR] Tag $moving_tag not found in $repo_slug"
        return 2
    fi

    # Prefer a release tag's peeled commit over its tag object when both are listed.
    local latest_version
    latest_version=$(TARGET="$target_commit" perl -ane '
        my ($sha, $ref) = @F;
        next unless $ref =~ m{^refs/tags/v(\d+(?:\.\d+)+)(\^\{\})?$};
        my ($ver, $peeled) = ($1, defined $2);
        $commit{$ver} = $sha if $peeled || !exists $commit{$ver};
        END {
            my @hits = grep { $commit{$_} eq $ENV{TARGET} } keys %commit;
            print scalar(@hits) == 1 ? $hits[0] : "";
        }
    ' <<< "$refs")
    if [[ -z "$latest_version" ]]; then
        echo "  [ERROR] No single v<version> tag shares commit $target_commit with $moving_tag"
        return 2
    fi
    echo "  Version at $moving_tag: $latest_version"

    if [[ "$current_version" == "$latest_version" ]]; then
        echo "  [SKIP] Already at $moving_tag"
        return 1
    fi

    local -a suffixes=()
    local -a hashes=()
    IFS=',' read -ra platform_pairs <<< "$platforms_str"
    for pair in "${platform_pairs[@]}"; do
        local asset_suffix="${pair%%/*}"
        local asset_url
        asset_url=$(perl -ne 'print "$1\n" if /url\s*=\s*"([^"]+)"/' "$default_nix" \
            | grep -F -- "$asset_suffix" | head -n 1 \
            | perl -pe "s/\\\$\\{version\\}/${latest_version}/g")
        if [[ -z "$asset_url" ]]; then
            echo "  [ERROR] No url for $asset_suffix in $default_nix"
            return 2
        fi

        echo "  Fetching hash for $asset_url ..."
        local raw_hash
        raw_hash=$(nix-prefetch-url "$asset_url" --type sha256 2>/dev/null)
        if [[ -z "$raw_hash" ]]; then
            echo "  [ERROR] Failed to prefetch $asset_url"
            return 2
        fi

        local new_hash
        new_hash=$(nix hash convert --hash-algo sha256 --to sri "$raw_hash")
        if [[ ! "$new_hash" =~ ^sha256-[A-Za-z0-9+/]+=*$ ]]; then
            echo "  [ERROR] Invalid hash format: $new_hash"
            return 2
        fi
        suffixes+=("$asset_suffix")
        hashes+=("$new_hash")
    done

    local i
    for i in "${!suffixes[@]}"; do
        ASSET_SUFFIX="${suffixes[$i]}" NEW_HASH="${hashes[$i]}" \
            perl -0777 -pi -e '
                my $suffix = $ENV{ASSET_SUFFIX};
                my $hash   = $ENV{NEW_HASH};
                s|(\Q$suffix\E[^\n]*\n\s*hash\s*=\s*")[^"]+"|${1}${hash}"|;
            ' "$default_nix"
        if ! grep -qF -- "${hashes[$i]}" "$default_nix"; then
            echo "  [ERROR] Hash for ${suffixes[$i]} was not written; $default_nix is partially updated"
            return 2
        fi
    done
    perl -pi -e "s/version = \"[^\"]+\"/version = \"${latest_version}\"/" "$default_nix"

    echo "  [OK] $nix_pkg updated to $latest_version"
    return 0
}

# Dispatch a package to the appropriate update strategy
update_package_dispatch() {
    local pkg="$1"

    if is_skip_package "$pkg"; then
        echo "Skipping: $pkg (manual update required)"
        return 1
    elif is_npm_package "$pkg"; then
        update_npm_package "$pkg"
    elif is_npm_platform_binary_package "$pkg"; then
        update_npm_platform_binary_package "$pkg"
    elif is_github_unstable_package "$pkg"; then
        update_github_unstable_package "$pkg"
    elif is_github_tag_binary_package "$pkg"; then
        update_github_tag_binary_package "$pkg"
    else
        update_package "$pkg"
    fi
}

# Extract all package names from default.nix. Platform-guarded entries span several lines and never
# match the one-line pattern, so the platform binary lists are added by name.
extract_packages() {
    {
        grep -E '^\s+[a-zA-Z][a-zA-Z0-9_-]*\s*=\s*pkgs\.callPackage' "$REPO_ROOT/default.nix" \
            | perl -pe 's/^\s+([a-zA-Z][a-zA-Z0-9_-]*)\s*=.*/$1/'
        local entry
        for entry in "${NPM_PLATFORM_BINARY_PACKAGES[@]}" "${GITHUB_TAG_BINARY_PACKAGES[@]}"; do
            echo "${entry%%:*}"
        done
    } | awk '!seen[$0]++'
}

main() {
    check_prerequisites

    echo "=== NUR Package Update Script ==="
    echo "Started at: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo ""

    local updated=0
    local skipped=0
    local failed=0

    echo "=== Updating Packages ==="
    while IFS= read -r pkg; do
        local rc=0
        update_package_dispatch "$pkg" || rc=$?
        if [[ $rc -eq 0 ]]; then
            ((updated++)) || true
        elif [[ $rc -eq 2 ]]; then
            ((failed++)) || true
        else
            ((skipped++)) || true
        fi
        echo ""
    done < <(extract_packages)

    echo "=== Summary ==="
    echo "Packages updated: $updated"
    echo "Packages skipped: $skipped"
    echo "Packages failed:  $failed"
    echo "Completed at: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
}

main "$@"
