#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Runs scripts/bump.sh on a copy of the tracked files and fails unless it writes what the
# knoggin-bump workflow relies on: the first bump releases MAJOR.MINOR.0 through
# Release-As, a later Knoggin patch moves the module's PATCH without one, a new
# MAJOR.MINOR after a release gets Release-As again, a second bump before a release
# replaces the unreleased row, only README.md changes, and a malformed argument or an
# older Knoggin is refused with nothing written.
#
# Usage: scripts/test-bump.sh   (needs git and jq)
set -eu

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'rm -rf "$work"; exit 130' INT
trap 'rm -rf "$work"; exit 143' TERM
cd "$(git rev-parse --show-toplevel)"
git ls-files -z | xargs -0 tar -cf - | tar -xf - -C "$work"
cd "$work"

a=sha256:$(printf '%064d' 0 | tr 0 a)
b=sha256:$(printf '%064d' 0 | tr 0 b)
c=sha256:$(printf '%064d' 0 | tr 0 c)
status=0
# expect <what> <command...>: the command must succeed.
expect() {
    what=$1
    shift
    if "$@" > /dev/null 2>&1; then echo "ok: $what"; else echo "test-bump: $what failed" >&2; status=1; fi
}
# snapshot [file]: every file of the copy but the one named, with its checksum.
snapshot() { find . -type f ! -path "./${1:-}" -exec cksum {} + | sort; }
# refuse <what> <arguments...>: scripts/bump.sh exits 2 and changes no file.
refuse() {
    what=$1
    shift
    before=$(snapshot)
    code=0
    scripts/bump.sh "$@" > /dev/null 2>&1 || code=$?
    if [ "$code" -eq 2 ] && [ "$(snapshot)" = "$before" ]; then
        echo "ok: $what is refused"
    else
        echo "test-bump: $what was not refused with nothing written (exit $code)" >&2
        status=1
    fi
}
# rows: the module versions of the README's version table, top to bottom.
rows() { awk -F'|' '/^\| [0-9]/ { gsub(/ /, "", $2); printf "%s%s", s, $2; s = " " }' README.md; }

echo '{}' > .release-please-manifest.json
others=$(snapshot README.md)
out=$(scripts/bump.sh 0.1.0 "$a" 2> /dev/null)
expect "the first bump is 0.1.0 with Release-As" [ "$out" = "module=0.1.0
release_as=0.1.0" ]
expect "the README row replaces the unreleased one" [ "$(grep -c '^| 0\.1\.0 |' README.md)" = 1 ]
expect "the README row" grep -qxF "| 0.1.0 | 0.1.0 | \`$a\` |" README.md
expect "no file but README.md changes" [ "$(snapshot README.md)" = "$others" ]

echo '{".": "0.1.0"}' > .release-please-manifest.json
out=$(scripts/bump.sh 0.1.1 "$b" 2> /dev/null)
expect "a Knoggin patch moves PATCH without Release-As" [ "$out" = "module=0.1.1
release_as=" ]
out=$(scripts/bump.sh 0.1.2 "$c" 2> /dev/null)
expect "a second bump before a release keeps the version" [ "$out" = "module=0.1.1
release_as=" ]
expect "the unreleased row is replaced, the released one kept" [ "$(rows)" = "0.1.1 0.1.0" ]
expect "the replacing row" grep -qxF "| 0.1.1 | 0.1.2 | \`$c\` |" README.md
refuse "an older Knoggin MINOR" 0.0.9 "$a"

# After the 0.1.1 release: a patch bump that is never released, then a new MINOR.
echo '{".": "0.1.1"}' > .release-please-manifest.json
out=$(scripts/bump.sh 0.1.3 "$a" 2> /dev/null)
expect "a Knoggin patch after a release moves PATCH" [ "$out" = "module=0.1.2
release_as=" ]
expect "the patch row goes on top" [ "$(rows)" = "0.1.2 0.1.1 0.1.0" ]
out=$(scripts/bump.sh 0.2.0 "$b" 2> /dev/null)
expect "a new MINOR after a release is MAJOR.MINOR.0 with Release-As" [ "$out" = "module=0.2.0
release_as=0.2.0" ]
expect "the new MINOR's row replaces the unreleased patch row, released rows kept" [ "$(rows)" = "0.2.0 0.1.1 0.1.0" ]
expect "the new MINOR's row" grep -qxF "| 0.2.0 | 0.2.0 | \`$b\` |" README.md
out=$(scripts/bump.sh 0.2.1 "$c" 2> /dev/null)
expect "a second bump of a new MINOR before its release keeps Release-As" [ "$out" = "module=0.2.0
release_as=0.2.0" ]
expect "the second bump's row" grep -qxF "| 0.2.0 | 0.2.1 | \`$c\` |" README.md

# Versions compare as numbers: 0.10 is newer than 0.2, 1.0 newer than 0.10.
echo '{".": "0.2.0"}' > .release-please-manifest.json
out=$(scripts/bump.sh 0.10.0 "$a" 2> /dev/null)
expect "0.10.0 after 0.2.0 is a new MINOR" [ "$out" = "module=0.10.0
release_as=0.10.0" ]
echo '{".": "0.10.0"}' > .release-please-manifest.json
out=$(scripts/bump.sh 1.0.0 "$b" 2> /dev/null)
expect "a new MAJOR is MAJOR.MINOR.0 with Release-As" [ "$out" = "module=1.0.0
release_as=1.0.0" ]
expect "every released row kept, newest on top" [ "$(rows)" = "1.0.0 0.10.0 0.2.0 0.1.1 0.1.0" ]

# Malformed arguments and an older MAJOR, refused before anything is written.
echo '{".": "1.0.0"}' > .release-please-manifest.json
nl='
'
refuse "a call with no argument"
refuse "a call with one argument" 1.0.1
refuse "a call with three arguments" 1.0.1 "$a" 1.0.1
refuse "an empty version" "" "$a"
refuse "a version of two parts" 1.0 "$a"
refuse "a version of four parts" 1.0.1.1 "$a"
refuse "a version with a v" v1.0.1 "$a"
refuse "a pre-release version" 1.0.1-rc.1 "$a"
refuse "a version with a letter for PATCH" 1.0.x "$a"
refuse "a version with a second line" "1.0.1${nl}x" "$a"
refuse "a digest without sha256:" 1.0.1 "${a#sha256:}"
refuse "a sha512 digest" 1.0.1 "sha512:${a#sha256:}"
refuse "a digest of 63 hex digits" 1.0.1 "${a%a}"
refuse "a digest of 65 hex digits" 1.0.1 "${a}a"
refuse "a digest in capitals" 1.0.1 "sha256:$(printf '%064d' 0 | tr 0 A)"
refuse "a digest with a second line" 1.0.1 "$a${nl}x"
refuse "an older Knoggin MAJOR" 0.11.0 "$a"

[ "$status" -eq 0 ] && echo "test-bump: scripts/bump.sh writes what the bump workflow relies on"
exit "$status"
