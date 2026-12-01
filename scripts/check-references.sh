#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Fails when a tracked file points at private planning notes instead of describing what
# the module does, or when a file whose format can hold a comment lacks the licence line.
#
# Usage: scripts/check-references.sh
set -eu

cd "$(git rev-parse --show-toplevel)"

# What counts as a private reference, one regular expression per line (Perl syntax).
# Planning IDs (one or two capitals and one or two digits, or two digits, a hyphen and
# two digits) are matched case-sensitively, so q4 or p95 stay ordinary words. Real
# terms of that shape go in scripts/check-references.allow, one per line. Phrases
# are matched in any case, and each space in one also matches a line break followed by
# a comment marker. The lists end in the marker below, and are not scanned.
IDS='
\b[A-Z]{1,2}\d{1,2}\b
(?<![\d.-])\d\d-\d\d(?![\d-])
' # scan-pattern
PHRASES='
\bper the designs?\b
\bthe specs?\b
\btab (?:\x22|\xE2\x80\x9C)
spec-deviations
\bmilestones?\b
\bmeasurements? M\d
\bthe design (?:doc|document|note|reference)s?\b
gap-designs
notes/specs
(?<![\w./-])spec/
' # scan-pattern
ALLOW=$(grep -v '^#' scripts/check-references.allow | grep -v '^$' || true)
export IDS PHRASES ALLOW

# shellcheck disable=SC2016 # Perl, not shell.
hits=$(git ls-files -z | xargs -0 perl -0777 -ne '
    BEGIN {
        sub alternation { join "|", grep { length } split /\n/, shift }
        $ids = qr/${\ alternation($ENV{IDS})}/;
        my @allowed = grep { length } split /\n/, $ENV{ALLOW};
        $allowed = @allowed ? qr/\b(?:${\ join "|", map { quotemeta } @allowed})\b/ : qr/(?!)/;
        ($p = alternation($ENV{PHRASES})) =~ s/ /\\s+(?:(?:#|\/\/|\\*|--|<!--)\\s*)?/g;
        $phrases = qr/$p/i;
    }
    # The pattern lists themselves: from NAME=<quote> to <quote> # scan-pattern.
    s/^[A-Z]+=\x27\n.*?\n\x27 # scan-pattern\n//msg;
    my $n = 0;
    for my $line (split /\n/) {
        $n++;
        (my $rest = $line) =~ s/$allowed//g;
        print "$ARGV:$n: $line\n" if $rest =~ $ids;
    }
    while (/$phrases/g) {
        my $line = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
        print "$ARGV:$line: $&\n";
    }
')
status=0
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    echo "check-references: the lines above refer to private notes; describe the behaviour instead" >&2
    status=1
fi

# Every file that can hold a comment carries the licence line near its top.
missing=$(git ls-files | while IFS= read -r f; do
    case "$f" in
        (LICENSE) continue ;;
        (*.tf | *.hcl | *.yaml | *.yml | *.sh | *.env | *.md | .gitignore) ;;
        (*) continue ;;
    esac
    head -n 3 "$f" | grep -q 'SPDX-License-Identifier: Apache-2.0' || echo "$f"
done)
if [ -n "$missing" ]; then
    printf '%s\n' "$missing"
    echo "check-references: the files above lack the line SPDX-License-Identifier: Apache-2.0" >&2
    status=1
fi

[ "$status" -eq 0 ] && echo "check-references: clean"
exit "$status"
