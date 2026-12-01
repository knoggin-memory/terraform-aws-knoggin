<!-- SPDX-License-Identifier: Apache-2.0 -->
# Contributing

Changes come as pull requests against `main`. The check `ci-ok` must pass.

## Sign-off

Every commit carries a `Signed-off-by` line (`git commit -s`), certifying the
[Developer Certificate of Origin](https://developercertificate.org/). CI checks it.

## Running the tests

Tests run only through the wrapper, one tool at a time:

```sh
scripts/test.sh terraform
scripts/test.sh tofu
```

The tool on your PATH must be one of the versions `ci/pins.env` names. The wrapper
refuses a test file of any kind (`.tftest.hcl`, `.tftest.json`, `.tofutest.hcl`,
`.tofutest.json`) without a real top-level `mock_provider "aws"`, with an alias on it, or
with a `provider` block. It runs the tool with an environment cleared of everything but
`PATH`, a fresh `HOME`, a provider cache, and `AWS_CONFIG_FILE=/dev/null`,
`AWS_SHARED_CREDENTIALS_FILE=/dev/null` and `AWS_EC2_METADATA_DISABLED=true`, so no AWS
credential of your machine can reach it. It pins the provider version of `ci/pins.env`
for the run, and runs `fmt`, `init`, `validate` and `test` in the root and in
`examples/complete`. Never run `plan` or `apply` against a real account while working on
the module.

CI runs the wrapper on four cells: the newest release and 1.8 of Terraform and of
OpenTofu, at the versions in `ci/pins.env`. It also runs `scripts/check-references.sh`,
`scripts/test-bump.sh`, shellcheck, actionlint and zizmor.

## Rules for changes

- Every file that can hold a comment starts with `SPDX-License-Identifier: Apache-2.0`.
- Comments, docs, test names and commit messages describe behaviour and stand alone.
- Every new tool, provider or action is at least seven days old when pinned, by checksum
  or commit.
- Terms that look like planning IDs but are real (an instance type, say) go in
  `scripts/check-references.allow`.
- No lock file is committed: Terraform and OpenTofu record different registry hosts.

## Versions

The module's MAJOR.MINOR follows the Knoggin version it is made for; its PATCH is the
module's own. Tags are `vMAJOR.MINOR.PATCH`.

release-please keeps a release pull request open with `CHANGELOG.md` and the next
version; merging it tags the release. A release moves PATCH only, whatever the commit
types. To move to a new Knoggin release, run the `knoggin-bump` workflow with its
version. It reads the image digest from GHCR, verifies the image's build attestation, and
opens a pull request that writes the row of the next module version in the README's
version table (`scripts/bump.sh` makes the edit; `scripts/test-bump.sh` tests it). When
the Knoggin MAJOR.MINOR is new, that pull request carries a `Release-As` footer, so the
next release is `vMAJOR.MINOR.0`.
