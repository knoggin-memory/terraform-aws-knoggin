#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# The only way the module's tests run, locally and in CI. Every test runs against mock
# providers, with an environment cleared of every credential: nothing here can reach a
# cloud account.
#
# It checks that every test file mocks the AWS provider, pins the provider for the run,
# then runs fmt, init, validate and test with the named tool from PATH.
#
# Usage: scripts/test.sh <terraform|tofu>
set -eu

tool=${1:-}
case "$tool" in
    (terraform | tofu) ;;
    (*) echo "usage: scripts/test.sh <terraform|tofu>" >&2; exit 2 ;;
esac
bin=$(command -v "$tool") || { echo "test: $tool is not on PATH" >&2; exit 2; }

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
# shellcheck source=ci/pins.env
. ./ci/pins.env

# The tool is one of the two versions CI tests for it.
version=$("$bin" version | head -n 1 | sed -E 's/^[A-Za-z]+ v//')
case "$tool" in
    (terraform) pinned="$TERRAFORM_NEWEST $TERRAFORM_FLOOR" ;;
    (tofu) pinned="$TOFU_NEWEST $TOFU_FLOOR" ;;
esac
case " $pinned " in
    (*" $version "*) ;;
    (*) echo "test: $tool is $version; use one of the versions ci/pins.env names: $pinned" >&2; exit 2 ;;
esac

status=0

# Every test file, of each kind either tool runs, has a real top-level mock_provider
# "aws" once comments are removed, and no provider block, so nothing in a test can
# reach a real API.
tests=$(find . \( -name '*.tftest.hcl' -o -name '*.tftest.json' -o -name '*.tofutest.hcl' -o -name '*.tofutest.json' \) \
    -not -path '*/.terraform/*' | sort)
if [ -n "$tests" ]; then
    # shellcheck disable=SC2016 # Perl, not shell.
    # shellcheck disable=SC2086 # One file name per word.
    perl -MJSON::PP -e '
        # HCL without comments: strings are kept, heredoc bodies are dropped.
        sub strip {
            my ($t) = @_;
            my ($o, $i, $n) = ("", 0, length $t);
            while ($i < $n) {
                my $c = substr($t, $i, 1);
                if ($c eq "\"") {
                    my $j = $i + 1;
                    while ($j < $n) {
                        my $d = substr($t, $j, 1);
                        if ($d eq "\\") { $j += 2; next }
                        last if $d eq "\"" || $d eq "\n";
                        $j++;
                    }
                    $o .= substr($t, $i, $j - $i + 1);
                    $i = $j + 1;
                } elsif (substr($t, $i, 2) eq "/*") {
                    my $e = index($t, "*/", $i + 2);
                    $e = $n - 2 if $e < 0;
                    $o .= "\n" x (substr($t, $i, $e + 2 - $i) =~ tr/\n//);
                    $i = $e + 2;
                } elsif ($c eq "#" || substr($t, $i, 2) eq "//") {
                    my $e = index($t, "\n", $i);
                    $i = $e < 0 ? $n : $e;
                } elsif (substr($t, $i) =~ /\A<<-?([A-Za-z_]\w*)[^\n]*\n/) {
                    my ($marker, $start) = ($1, $i + length $&);
                    if (substr($t, $start) =~ /^[ \t]*\Q$marker\E[ \t]*$/m) {
                        $o .= "<<$marker\n";
                        $i = $start + $+[0];
                    } else {
                        $o .= $c;
                        $i++;
                    }
                } else {
                    $o .= $c;
                    $i++;
                }
            }
            return $o;
        }
        my $bad = 0;
        for my $f (@ARGV) {
            open(my $fh, "<", $f) or die "$f: $!\n";
            my $t = do { local $/; <$fh> };
            close $fh;
            my (%mock, %alias, $provider);
            if ($f =~ /\.json$/) {
                my $d = eval { decode_json($t) };
                if (ref $d ne "HASH") { print "test: $f is not a JSON object\n"; $bad = 1; next }
                my $m = $d->{mock_provider};
                for my $item (ref $m eq "ARRAY" ? @$m : ($m)) {
                    next unless ref $item eq "HASH";
                    for my $name (keys %$item) {
                        $mock{$name} = 1;
                        my $body = $item->{$name};
                        for my $b (ref $body eq "ARRAY" ? @$body : ($body)) {
                            $alias{$name} = 1 if ref $b eq "HASH" && exists $b->{alias};
                        }
                    }
                }
                $provider = exists $d->{provider};
            } else {
                my $s = strip($t);
                # An empty block, {}, or a body that ends at a closing brace of its own line.
                while ($s =~ /^mock_provider[ \t]+"([^"]+)"[ \t]*\{(?:[ \t]*\}|(.*?)^\})/msg) {
                    my ($name, $body) = ($1, $2 // "");
                    $mock{$name} = 1;
                    $alias{$name} = 1 if $body =~ /^[ \t]*alias[ \t]*=/m;
                }
                $provider = $s =~ /^[ \t]*provider[ \t]+"?\w/m;
            }
            if (!$mock{aws}) { print "test: $f has no top-level mock_provider \"aws\"\n"; $bad = 1 }
            if ($provider) { print "test: $f configures a real provider\n"; $bad = 1 }
            # An aliased mock leaves the real, unaliased provider in place.
            for my $name (grep { $alias{$_} } qw(aws)) {
                print "test: $f gives mock_provider \"$name\" an alias\n";
                $bad = 1;
            }
        }
        exit $bad;
    ' $tests || status=1
fi

[ "$status" -eq 0 ] || exit "$status"

# The folders with a versions.tf: the root module and the example.
dirs=$(find . -name versions.tf -not -path '*/.terraform/*' -exec dirname {} \; | sort)

work=$(mktemp -d)
cleanup() {
    for d in $dirs; do
        rm -f "$d/versions_override.tf" "$d/.terraform.lock.hcl"
    done
    rm -rf "$work"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

cache="${TEST_PLUGIN_CACHE:-$root/.tools/plugin-cache/$tool}"
mkdir -p "$cache" "$work/home"

# run <dir> <arguments...>: the tool in <dir>, with nothing of this machine's
# environment but PATH.
run() {
    dir=$1
    shift
    echo "== $tool $* ($dir)"
    (cd "$dir" && env -i PATH="$PATH" HOME="$work/home" TF_PLUGIN_CACHE_DIR="$cache" TF_IN_AUTOMATION=1 \
        AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true \
        "$bin" "$@")
}

"$bin" version
# Before the pins below are written: they are not formatted for fmt.
run . fmt -check -recursive

# The exact provider version for this run, without a lock file.
for d in $dirs; do
    {
        echo "# Written by scripts/test.sh for one run."
        echo "terraform {"
        echo "  required_providers {"
        echo "    aws = { source = \"hashicorp/aws\", version = \"$AWS_PROVIDER_VERSION\" }"
        echo "  }"
        echo "}"
    } > "$d/versions_override.tf"
    rm -f "$d/.terraform.lock.hcl"
done

for d in $dirs; do
    run "$d" init -backend=false -input=false
    run "$d" validate
done
for d in . examples/complete; do
    [ -d "$d" ] && run "$d" test
done
echo "test: all checks passed with $tool"
