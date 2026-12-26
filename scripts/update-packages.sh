#!/usr/bin/env bash
set -euo pipefail

# Update all packages in this NUR repository using nix-update
# Requires: nix-update from nixpkgs
#
# Packages that nix-update cannot follow (commit-pinned sources, moving-tag
# release binaries) use the custom update functions below.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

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
    # MCP servers
    "ast-grep-mcp:ast-grep/ast-grep-mcp:main"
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
    "fish-artisan-completion:adriaanzon/fish-artisan-completion:master"
    "fish-by-binds-yourself:atusy/by-binds-yourself:main"
    "fish-dart-completions:takeokunn/fish-dart-completions:main"
    "fish-ghq:decors/fish-ghq:master"
    "fish-nix-completions:kidonng/nix-completions.fish:master"
    "fish-nix-env:lilyball/nix-env.fish:master"
    # Theme packages
    "dracula-tig:dracula/tig:master"
    "dracula-sublime:dracula/sublime:master"
    "dracula-wallpaper:dracula/wallpaper:master"
    "sublime-gleam:molnarmark/sublime-gleam:main"
    "sublime-justfile:nk9/just_sublime:main"
    # Vim packages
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

# Packages with nothing for this script to update
# Format: "nix-pkg-name"
SKIP_PACKAGES=(
    "diff-highlight" # follows the git version in nixpkgs and has no source of its own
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
        echo "  [OK] $pkg checked"
        return 0
    else
        echo "  [ERROR] nix-update failed for $pkg"
        return 2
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

# Build one package for the current system. A package whose meta.platforms excludes this system
# cannot be checked here and passes.
build_package() {
    local pkg="$1"
    local available
    if ! available=$(nix-instantiate --eval --expr "
        let
          pkgs = import <nixpkgs> { };
          package = (import $REPO_ROOT/default.nix { inherit pkgs; }).\"$pkg\";
        in
        package != null && pkgs.lib.meta.availableOn pkgs.stdenv.hostPlatform package
    "); then
        echo "  [ERROR] $pkg does not evaluate"
        return 1
    fi
    if [[ "$available" != "true" ]]; then
        echo "  $pkg is not available on this system; not built"
        return 0
    fi
    echo "  Building $pkg..."
    nix-build "$REPO_ROOT/default.nix" -A "$pkg" --no-out-link
}

# Update one package and keep the change only when the package still builds.
# Returns 0 when updated, 1 when unchanged, 2 when the update failed.
update_and_verify() {
    local pkg="$1"
    local default_nix="$REPO_ROOT/pkgs/$pkg/default.nix"
    local backup
    if ! backup=$(mktemp) || ! cp "$default_nix" "$backup"; then
        echo "  [ERROR] Could not back up $default_nix"
        return 2
    fi

    local rc=0
    update_package_dispatch "$pkg" || rc=$?
    if [[ $rc -ne 2 ]] && ! cmp -s "$backup" "$default_nix"; then
        if build_package "$pkg"; then
            rc=0
        else
            echo "  [ERROR] $pkg does not build after the update"
            rc=2
        fi
    elif [[ $rc -eq 0 ]]; then
        rc=1
    fi
    if [[ $rc -eq 2 ]]; then
        if ! cp "$backup" "$default_nix"; then
            echo "FATAL: could not restore $default_nix" >&2
            exit 3
        fi
    fi
    rm -f "$backup"
    return "$rc"
}

# Dispatch a package to the appropriate update strategy
update_package_dispatch() {
    local pkg="$1"

    if is_skip_package "$pkg"; then
        echo "Skipping: $pkg"
        return 1
    elif is_github_unstable_package "$pkg"; then
        update_github_unstable_package "$pkg"
    elif is_github_tag_binary_package "$pkg"; then
        update_github_tag_binary_package "$pkg"
    else
        update_package "$pkg"
    fi
}

# Extract all package names from default.nix. Platform-guarded entries span several lines and never
# match the one-line pattern, so the platform binary list is added by name.
extract_packages() {
    {
        grep -E '^\s+[a-zA-Z][a-zA-Z0-9_-]*\s*=\s*pkgs\.callPackage' "$REPO_ROOT/default.nix" \
            | perl -pe 's/^\s+([a-zA-Z][a-zA-Z0-9_-]*)\s*=.*/$1/'
        local entry
        for entry in "${GITHUB_TAG_BINARY_PACKAGES[@]}"; do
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
    local -a failed=()

    echo "=== Updating Packages ==="
    while IFS= read -r pkg; do
        local rc=0
        update_and_verify "$pkg" || rc=$?
        if [[ $rc -eq 0 ]]; then
            ((updated++)) || true
        elif [[ $rc -eq 2 ]]; then
            failed+=("$pkg")
        else
            ((skipped++)) || true
        fi
        echo ""
    done < <(extract_packages)

    echo "=== Summary ==="
    echo "Packages updated: $updated"
    echo "Packages skipped: $skipped"
    echo "Packages failed:  ${#failed[@]}${failed[*]:+ (${failed[*]})}"
    echo "Completed at: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"

    [[ ${#failed[@]} -eq 0 ]]
}

main "$@"
