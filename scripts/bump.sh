#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Moves the module to a Knoggin release whose image was verified first
# (.github/workflows/knoggin-bump.yml verifies its build attestation, then runs this):
# writes the row of the next module version, with the Knoggin version and the image
# digest, in the README's version table. The image itself stays a variable: operators
# copy it into an ECR repository of their own account by that digest.
#
# The next module version is the one release-please makes: MAJOR.MINOR.0 of the Knoggin
# version when its MAJOR.MINOR differs from the module's (that needs a Release-As
# footer), else the module's next patch. Prints module=<version> and
# release_as=<version, or nothing when no footer is needed>.
#
# Usage: scripts/bump.sh <knoggin version> sha256:<64 hex>
set -eu

usage() { echo "usage: scripts/bump.sh <knoggin version> sha256:<64 hex>" >&2; exit 2; }
[ $# -eq 2 ] || usage
# grep below matches line by line, so a second line could hide behind a valid first one.
case "$*" in (*'
'*) echo "bump: an argument holds a line break" >&2; usage ;; esac
knoggin=$1
digest=$2
printf '%s\n' "$knoggin" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "bump: $knoggin is not X.Y.Z" >&2; usage; }
printf '%s\n' "$digest" | grep -Eq '^sha256:[0-9a-f]{64}$' || { echo "bump: $digest is not sha256:<64 hex>" >&2; usage; }

cd "$(dirname "$0")/.."

# The module's released version; none before the first release.
current=$(jq -r '."." // "0.0.0"' .release-please-manifest.json)
cur_major=${current%%.*}
cur_minor=${current#*.}
cur_minor=${cur_minor%%.*}
new_major=${knoggin%%.*}
new_minor=${knoggin#*.}
new_minor=${new_minor%%.*}
if [ "$new_major" -lt "$cur_major" ] || { [ "$new_major" -eq "$cur_major" ] && [ "$new_minor" -lt "$cur_minor" ]; }; then
    echo "bump: Knoggin $knoggin is older than the module's $current; the module only moves forward" >&2
    exit 2
fi
if [ "${knoggin%.*}" = "${current%.*}" ]; then
    module="${current%.*}.$((${current##*.} + 1))"
    release_as=
else
    module="${knoggin%.*}.0"
    release_as=$module
fi

# The new row goes on top. Rows of module versions newer than the last release were
# never released, and the next release is this one: the new row replaces them.
row="| $module | $knoggin | \`$digest\` |"
awk -v current="$current" -v row="$row" '
    function newer(a, b,    x, y, i) {
        split(a, x, "."); split(b, y, ".")
        for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
        return 0
    }
    { split($0, f, "|"); c = f[2]; gsub(/ /, "", c) }
    c ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ && newer(c, current) { next }
    /^\| --- \| --- \| --- \|$/ && !done { print; print row; done = 1; next }
    { print }
' README.md > README.md.new
mv README.md.new README.md
grep -qxF "$row" README.md || { echo "bump: no version table in README.md" >&2; exit 1; }

echo "bump: module $module installs Knoggin $knoggin ($digest)" >&2
echo "module=$module"
echo "release_as=$release_as"
