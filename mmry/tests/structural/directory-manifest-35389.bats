#!/usr/bin/env bats
# directory-manifest-35389.bats - the plugin's directory listing details are in its manifest
# (#35389, requirement 1).
#
# The Claude plugin directory reads the listing from mmry/.claude-plugin/plugin.json: icon, license,
# homepage, repository, privacyPolicyUrl, termsOfServiceUrl, documentationUrl and supportUrl
# (code.claude.com/docs/en/plugins/manifest-reference, "Directory listing fields"). It requires a
# LICENSE in the plugin folder or a license field, and the icon must be a square PNG or JPEG inside
# the plugin, 512 to 2048 px a side and under 2 MB; SVG and WebP are refused (the validator's own
# ICON_MISSING text on Claude Code 2.1.346). The listing fields belong in plugin.json only: in the
# marketplace entry the validator reports each one as an unknown field.
#
# network.hosts lists the hosts the plugin reaches. It allows or blocks nothing; `claude plugin
# validate` reads it, and without it reports "Hosts not declared". The hosts are the ones the
# request inventory found in the code (plans/MMRY/v1.41/seats/seat2/35389-request-inventory.md).
#
# Every check runs through _check_manifest, and the mutation tests below run that same function
# against a copy with one field changed, so each assertion is seen to refuse.

load '../helpers/test-helper'

EXPECTED_HOMEPAGE="https://mmryai.com"
EXPECTED_REPOSITORY="https://github.com/MMRY-AI/mmry-plugin"
EXPECTED_PRIVACY="https://mmryai.com/privacy"
EXPECTED_TERMS="https://mmryai.com/terms"
EXPECTED_DOCS="https://mmryai.com/setup"
EXPECTED_SUPPORT="https://github.com/MMRY-AI/mmry-plugin/issues"
EXPECTED_HOSTS="codeload.github.com,github.com,mmryai.com,raw.githubusercontent.com"
LISTING_FIELDS="icon privacyPolicyUrl termsOfServiceUrl documentationUrl supportUrl"

REPO_ROOT=""

setup() {
    REPO_ROOT="$(cd "$PLUGIN_ROOT/.." && pwd)"
}

# Width and height of a PNG, from its IHDR chunk, as "W H". Empty if the file is not a PNG.
_png_size() {
    local sig w h
    sig="$(od -An -tx1 -N8 "$1" 2>/dev/null | tr -d ' \n')"
    [[ "$sig" == "89504e470d0a1a0a" ]] || return 1
    # One read of the first 24 bytes, every byte collected whatever the line breaks: BSD od on macOS
    # printed nothing for a second read at an offset, so the height came back empty there.
    od -An -v -tu1 -N24 "$1" | awk '{ for (i = 1; i <= NF; i++) b[n++] = $i }
        END { if (n < 24) exit 1
              printf "%d %d\n", b[16]*16777216 + b[17]*65536 + b[18]*256 + b[19],
                                b[20]*16777216 + b[21]*65536 + b[22]*256 + b[23] }'
}

# Checks manifest $1 for plugin folder $2 and marketplace file $3. Prints every problem; returns 1
# if there is one.
_check_manifest() {
    local m="$1" root="$2" market="$3" bad=0 v icon size w h f
    _field() { jq -r --arg k "$1" '.[$k] // "" | if type == "string" then . else "NOT-A-STRING" end' "$m"; }

    icon="$(_field icon)"
    if [[ -z "$icon" ]]; then
        echo "icon is not set"; bad=1
    elif [[ "$icon" != ./* || "$icon" == *..* ]]; then
        echo "icon is not a ./ path inside the plugin: $icon"; bad=1
    elif [[ ! -f "$root/${icon#./}" ]]; then
        echo "icon names a file that is not in the plugin: $icon"; bad=1
    else
        case "$icon" in
            *.png)
                if read -r w h < <(_png_size "$root/${icon#./}"); then
                    [[ "$w" == "$h" ]] || { echo "icon is not square: ${w}x${h}"; bad=1; }
                    (( w >= 512 && w <= 2048 )) || { echo "icon side $w is outside 512 to 2048"; bad=1; }
                else
                    echo "icon is not a PNG: $icon"; bad=1
                fi ;;
            *) echo "icon is not a .png (SVG and WebP are refused by the directory): $icon"; bad=1 ;;
        esac
        size="$(wc -c < "$root/${icon#./}" | tr -d '[:space:]')"
        (( size < 2097152 )) || { echo "icon is $size bytes, not under 2 MB"; bad=1; }
    fi

    [[ "$(_field license)" == "MIT" ]] || { echo "license is '$(_field license)', not MIT"; bad=1; }
    if [[ ! -f "$root/LICENSE" ]]; then
        echo "no LICENSE in the plugin folder"; bad=1
    elif ! cmp -s "$root/LICENSE" "$REPO_ROOT/LICENSE"; then
        echo "the plugin folder's LICENSE differs from the repository's"; bad=1
    elif ! grep -q '^MIT License' "$root/LICENSE"; then
        echo "the plugin folder's LICENSE is not the MIT license"; bad=1
    fi

    [[ "$(_field homepage)" == "$EXPECTED_HOMEPAGE" ]] || { echo "homepage is '$(_field homepage)'"; bad=1; }
    [[ "$(_field repository)" == "$EXPECTED_REPOSITORY" ]] || { echo "repository is '$(_field repository)'"; bad=1; }
    [[ "$(_field privacyPolicyUrl)" == "$EXPECTED_PRIVACY" ]] || { echo "privacyPolicyUrl is '$(_field privacyPolicyUrl)'"; bad=1; }
    [[ "$(_field termsOfServiceUrl)" == "$EXPECTED_TERMS" ]] || { echo "termsOfServiceUrl is '$(_field termsOfServiceUrl)'"; bad=1; }
    [[ "$(_field documentationUrl)" == "$EXPECTED_DOCS" ]] || { echo "documentationUrl is '$(_field documentationUrl)'"; bad=1; }
    [[ "$(_field supportUrl)" == "$EXPECTED_SUPPORT" ]] || { echo "supportUrl is '$(_field supportUrl)'"; bad=1; }

    v="$(jq -r '(.network.hosts // []) | if type == "array" then sort | join(",") else "NOT-AN-ARRAY" end' "$m")"
    [[ "$v" == "$EXPECTED_HOSTS" ]] || { echo "network.hosts is '$v', expected '$EXPECTED_HOSTS'"; bad=1; }

    # Only the five directory listing fields are refused there; a marketplace entry may carry
    # homepage, repository and license (manifest-reference, "Marketplace entries and the manifest").
    for f in $LISTING_FIELDS; do
        if jq -e --arg k "$f" '.plugins[] | select(.name == "mmry") | has($k)' "$market" >/dev/null; then
            echo "the marketplace entry carries the listing field $f"; bad=1
        fi
    done
    return "$bad"
}

@test "35389 R1: plugin.json carries the icon, MIT license, homepage, repository, privacy, terms, docs, support and hosts" {
    run _check_manifest "$PLUGIN_ROOT/.claude-plugin/plugin.json" "$PLUGIN_ROOT" "$REPO_ROOT/.claude-plugin/marketplace.json"
    [[ "$status" -eq 0 ]] || fail "$output"
}

@test "35389 R1: the icon is the approved MMRY AI tile, byte for byte" {
    local sum
    sum="$(sha256sum "$PLUGIN_ROOT/.claude-plugin/icon.png" | awk '{print $1}')"
    [[ "$sum" == "fa1cac5a44d3f56ad96c84e802ed9e7df7ad9f1553483b974421461e06cbb81d" ]] \
        || fail "icon.png is not the approved mmry-logo-tile.png (sha256 $sum)"
}

# ---- mutation: each field changed on its own makes the check fail --------------------------------

_mutated_fails() { # $1 jq program for plugin.json, $2 the reason it must give, $3 optional jq program for marketplace.json
    local m="$BATS_TEST_TMPDIR/plugin.json" mk="$BATS_TEST_TMPDIR/marketplace.json"
    jq "$1" "$PLUGIN_ROOT/.claude-plugin/plugin.json" > "$m"
    jq "${3:-.}" "$REPO_ROOT/.claude-plugin/marketplace.json" > "$mk"
    run _check_manifest "$m" "$PLUGIN_ROOT" "$mk"
    [[ "$status" -ne 0 ]] || fail "the check passed a manifest changed by: $1 ${3:-}"
    [[ "$output" == *"$2"* ]] || fail "it failed, but not for the mutated field (wanted: $2): $output"
}

@test "35389 R1 mutation: icon removed" { _mutated_fails 'del(.icon)' 'icon is not set'; }
@test "35389 R1 mutation: icon pointing at a file that is not there" { _mutated_fails '.icon = "./.claude-plugin/missing.png"' 'not in the plugin'; }
@test "35389 R1 mutation: icon pointing outside the plugin" { _mutated_fails '.icon = "../LICENSE"' 'not a ./ path'; }
@test "35389 R1 mutation: icon pointing at a non-PNG file" { _mutated_fails '.icon = "./LICENSE"' 'not a .png'; }
@test "35389 R1 mutation: license changed" { _mutated_fails '.license = "Apache-2.0"' 'license is'; }
@test "35389 R1 mutation: license removed" { _mutated_fails 'del(.license)' 'license is'; }
@test "35389 R1 mutation: homepage changed" { _mutated_fails '.homepage = "https://example.com"' 'homepage is'; }
@test "35389 R1 mutation: repository removed" { _mutated_fails 'del(.repository)' 'repository is'; }
@test "35389 R1 mutation: privacyPolicyUrl changed" { _mutated_fails '.privacyPolicyUrl = "https://mmryai.com/privacy-old"' 'privacyPolicyUrl is'; }
@test "35389 R1 mutation: privacyPolicyUrl removed" { _mutated_fails 'del(.privacyPolicyUrl)' 'privacyPolicyUrl is'; }
@test "35389 R1 mutation: termsOfServiceUrl removed" { _mutated_fails 'del(.termsOfServiceUrl)' 'termsOfServiceUrl is'; }
@test "35389 R1 mutation: documentationUrl removed" { _mutated_fails 'del(.documentationUrl)' 'documentationUrl is'; }
@test "35389 R1 mutation: supportUrl removed" { _mutated_fails 'del(.supportUrl)' 'supportUrl is'; }
@test "35389 R1 mutation: a host dropped from network.hosts" { _mutated_fails '.network.hosts |= .[1:]' 'network.hosts is'; }
@test "35389 R1 mutation: network removed" { _mutated_fails 'del(.network)' 'network.hosts is'; }
@test "35389 R1 mutation: a listing field put in the marketplace entry" {
    _mutated_fails '.' 'marketplace entry carries the listing field privacyPolicyUrl' '(.plugins[] | select(.name == "mmry")).privacyPolicyUrl = "https://mmryai.com/privacy"'
}

@test "35389 R1 mutation: a LICENSE in the plugin folder that differs from the repository's" {
    local root="$BATS_TEST_TMPDIR/root"
    mkdir -p "$root/.claude-plugin"
    cp "$PLUGIN_ROOT/.claude-plugin/icon.png" "$root/.claude-plugin/"
    printf 'Proprietary\n' > "$root/LICENSE"
    run _check_manifest "$PLUGIN_ROOT/.claude-plugin/plugin.json" "$root" "$REPO_ROOT/.claude-plugin/marketplace.json"
    [[ "$status" -ne 0 ]] || fail "the check passed a plugin folder whose LICENSE is not the MIT license"
    [[ "$output" == *"LICENSE differs"* ]] || fail "it failed, but not on the LICENSE: $output"
}

@test "35389 R1 mutation: no LICENSE in the plugin folder" {
    local root="$BATS_TEST_TMPDIR/root"
    mkdir -p "$root/.claude-plugin"
    cp "$PLUGIN_ROOT/.claude-plugin/icon.png" "$root/.claude-plugin/"
    run _check_manifest "$PLUGIN_ROOT/.claude-plugin/plugin.json" "$root" "$REPO_ROOT/.claude-plugin/marketplace.json"
    [[ "$status" -ne 0 ]] || fail "the check passed a plugin folder with no LICENSE"
    [[ "$output" == *"no LICENSE"* ]] || fail "it failed, but not on the LICENSE: $output"
}

@test "35389 R1 mutation: an icon that is not square" {
    local root="$BATS_TEST_TMPDIR/root"
    mkdir -p "$root/.claude-plugin"
    cp "$PLUGIN_ROOT/LICENSE" "$root/LICENSE"
    # The approved icon with its IHDR height rewritten to 512: a PNG header for a 1024 x 512 image.
    { head -c 20 "$PLUGIN_ROOT/.claude-plugin/icon.png"; printf '\x00\x00\x02\x00'; tail -c +25 "$PLUGIN_ROOT/.claude-plugin/icon.png"; } \
        > "$root/.claude-plugin/icon.png"
    run _check_manifest "$PLUGIN_ROOT/.claude-plugin/plugin.json" "$root" "$REPO_ROOT/.claude-plugin/marketplace.json"
    [[ "$status" -ne 0 ]] || fail "the check passed a 1024 x 512 icon"
    [[ "$output" == *"not square"* ]] || fail "it failed, but not on the shape: $output"
}
