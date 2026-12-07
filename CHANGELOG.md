# Changelog

## Unreleased

Extracted from `infra/` in sib-swiss/single-cell-r-training, where it ran the
November 2026 single-cell course, and generalised into a reusable module.

### Added

- Optional SSH access: `ssh_public_key` and `ssh_allowed_cidrs`, plus an
  `ssh_command` output. Setting a key creates an `aws_key_pair`, opens port 22
  to `ssh_allowed_cidrs` only, and lets an admin in as `ubuntu`.

  SSM Session Manager remains the default and the only route when the key is
  unset (no port 22 exists). SSH is there because SSM needs `ssm:StartSession`
  on the operator's own IAM identity, and whoever runs the course often has EC2
  rights without the IAM rights to grant themselves that.

  `ssh_allowed_cidrs` has no default and is enforced by a precondition: setting
  a key without saying who may reach port 22 fails the plan. It is a separate
  list from `allowed_cidrs` — the web interface is for participants, a shell is
  not. Note that adding or removing the key replaces the instance, because
  `key_name` is immutable on AWS.
- `architecture` variable (`x86_64` | `arm64`). It selects the Ubuntu AMI
  architecture and the matching goose release asset (`x86_64-` vs
  `aarch64-unknown-linux-gnu`), so Graviton instance types work. The AMI data
  source now also filters on `architecture` explicitly, rather than relying on
  the name pattern alone.

  The module side is complete, but the course image is the real constraint: it
  must be published for `linux/arm64` at the pinned tag.

### Changed on extraction

- The AWS provider block moved out of the module to the caller. A module that
  configures its own provider cannot be used with `for_each` and cannot be
  removed cleanly. `var.region` went with it; the module takes
  `availability_zone` and inherits the provider's region.
- `credentials.csv` is written to the CALLING directory (`path.root`), not
  `path.module`. As a remote module, `path.module` is a checkout under
  `.terraform/modules` that `terraform init` wipes, so the hand-out list would
  have been written somewhere surprising and then deleted. The path is now
  configurable via `credentials_file`, and `null` skips the file in favour of
  the new sensitive `credentials` output.
- Course-specific defaults became required variables: `name`,
  `participant_count`, `instance_type`, `rstudio_base_image`. Previously these
  defaulted to the single-cell course's values, which in a shared module is a
  silent way to boot the wrong image or an oversized instance.
- `server/rstudio/Dockerfile` no longer defaults `BASE_IMAGE`. compose.yaml
  always passes it from `rstudio_base_image`.
- Added validation on `name`, `participant_count`, `extra_users` and
  `rstudio_base_image` (which must carry an explicit tag).
- Added outputs: `hostname`, `ssm_command`, `data_volume_id`, `credentials`.

### Not changed

The server side — `compose.yaml`, `bootstrap.sh`, `Caddyfile`,
`create_llm_keys.py`, `course_users.sh`, the LiteLLM template — is byte-for-byte
what ran the November 2026 course, apart from the Dockerfile ARG above.
