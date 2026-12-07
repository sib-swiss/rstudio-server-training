# rstudio-server-training

A Terraform module that stands up a shared RStudio Server on AWS for a training
course: one EC2 instance, one Linux account per participant, and an AI coding
agent wired to an LLM through a proxy that holds the real API key.

Any course with its own RStudio Docker image can use it. The course supplies the
image; this module supplies the server, the accounts, the HTTPS endpoint and the
metered LLM access.

```
internet ──443── Caddy (HTTPS) ── RStudio Server (course image + goose, one account per participant)
                                        │
                                        └── LiteLLM proxy ── OpenRouter
                                              └── Postgres (keys, budgets, spend)
```

All four run as Docker containers on the instance (`server/compose.yaml`). The
RStudio container is **your** course image plus a thin layer (`server/rstudio/`)
that adds the agent and creates the accounts, so the public image participants
run on their own laptops stays unchanged.

## Using it

In the course directory, create `infra/main.tf`:

```hcl
provider "aws" {
  region = "eu-central-1"
}

# Required. TF_VAR_* sets variables of the ROOT module only, never a module's
# inputs directly, so the key has to be declared here and passed down.
variable "openrouter_api_key" {
  type      = string
  sensitive = true
}

module "course_server" {
  source = "github.com/sib-swiss/rstudio-server-training?ref=v1.0.0"

  # --- required ---------------------------------------------------------
  name               = "proteomics-2027-03"       # one per course RUN
  participant_count  = 24                         # include spares
  instance_type      = "r7i.4xlarge"              # ~12-16 GiB per participant
  rstudio_base_image = "sibswiss/training-proteomics-rstudio:2027.1"
  openrouter_api_key = var.openrouter_api_key

  # --- optional ---------------------------------------------------------
  # Every value shown is the default; delete any line you are not changing.

  # placement and hardware
  availability_zone = "eu-central-1a" # must be inside the provider's region
  architecture      = "x86_64"        # "arm64" for Graviton (r8g, m8g, c8g, t4g)
  root_volume_gb    = 100             # OS, Docker images AND container /tmp
  data_volume_gb    = 600             # /home, /group_work, LiteLLM db, certs

  # accounts
  extra_users = []  # trainers, e.g. ["trainer1", "trainer2"]
  group_count = 4   # pre-made /group_work/group1..N; 0 for none

  # who can reach the web interface
  allowed_cidrs = ["0.0.0.0/0"] # narrow if everyone is on one network

  # admin shell. Leave both null to use SSM Session Manager (no open port).
  # Setting a key opens port 22 instead; see "Getting an admin shell" below.
  ssh_public_key    = null # e.g. file("~/.ssh/id_ed25519.pub")
  ssh_allowed_cidrs = null # required once ssh_public_key is set, e.g. ["1.2.3.4/32"]

  # LLM access
  openrouter_model        = "deepseek/deepseek-v4.1-flash-1017" # proxy calls this
  llm_model_alias         = "deepseek-v4.1-flash"               # participants see this
  llm_budget_per_user_usd = 10                                  # whole course, per account
  llm_rpm_per_user        = 60

  # pinned software
  goose_version   = "v1.53.0"
  litellm_version = "v1.102.4"

  # hand-out list; relative to the directory terraform runs in.
  # null skips the file and leaves only the `credentials` output.
  credentials_file = "credentials.csv"
}

# A module's outputs are NOT automatically root outputs: without these,
# `terraform output -raw instance_id` fails with "Output not found".
output "url" { value = module.course_server.url }
output "hostname" { value = module.course_server.hostname }
output "instance_id" { value = module.course_server.instance_id }
output "ssm_command" { value = module.course_server.ssm_command }
output "ssh_command" { value = module.course_server.ssh_command }
output "data_volume_id" { value = module.course_server.data_volume_id }

output "credentials" {
  value     = module.course_server.credentials
  sensitive = true
}
```

```bash
cd infra
export TF_VAR_openrouter_api_key=sk-or-v1-...
terraform init
terraform apply
```

`examples/single-cell/` is a complete working caller — copy it as your `infra/`.

**Pin a tag.** Tracking a branch means an unrelated change here can alter a
running server mid-course.

### Required variables

Five variables have no default, on purpose. Each is cost-bearing or
course-identifying, and a stale default is the kind of mistake that stays
invisible until it is expensive — the wrong course image boots and looks
perfectly fine, or a 64-vCPU instance runs all weekend.

| variable | why you must set it |
|---|---|
| `name` | Prefix for every AWS resource; one per course run. Two runs sharing it will collide. |
| `participant_count` | Adding accounts later **replaces the instance**. Include spares. |
| `instance_type` | The main cost decision. ~12–16 GiB RAM per participant. |
| `rstudio_base_image` | Your course image, with an **exact tag**. `:latest` is rejected for a real run by the tag check, and a moving tag means participants and trainers end up on different package versions. |
| `openrouter_api_key` | Course-only key with a credit limit. Pass via `TF_VAR_openrouter_api_key`. |

`terraform validate` will not catch a missing one; `terraform apply` will prompt.

See `variables.tf` for the rest — group directories, volume sizes, allowed
CIDRs, model, per-account budget and rate limit.

## How the API key stays hidden

- The OpenRouter key exists only in the LiteLLM container. The RStudio container
  never sees it.
- Each account gets its own LiteLLM key in `~/.config/goose/secrets.yaml`.
  Participants can read that key, but it works only against the proxy inside the
  server, only for the course model, and only up to `llm_budget_per_user_usd`.
- The secrets reach the instance through EC2 user data. IMDSv2 with a hop limit
  of 1 makes the metadata service — and therefore the user data and the instance
  role — unreachable from inside containers.
- Accounts are not in the `staff` group, so they cannot write to the shared R
  library.

**All secrets are also in the Terraform state.** Keep the state local, or in an
encrypted backend, and `terraform destroy` after the course.

## Before the first run

- Terraform ≥ 1.6 and the AWS CLI with credentials for the target account.
- **A way into an admin shell**, settled before course day — see
  [Getting an admin shell](#getting-an-admin-shell). Either route needs
  something arranged in advance: an IAM permission, or an SSH key passed to the
  module.
- **vCPU quota.** A large instance such as `r7i.16xlarge` needs 64 vCPUs under
  "Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances" in your
  region. Check Service Quotas well ahead; increases can take days.
- **OpenRouter key.** Create one for this course only, with a credit limit of
  roughly `participants × llm_budget_per_user_usd` plus a margin.

## Getting an admin shell

Administering the server — watching the bootstrap log, reading LLM spend,
restarting RStudio — means a root shell on the **host**, not inside a container.
There are two ways in, and you only need one. Both land in the same place.

### SSM Session Manager (default)

Nothing to configure, no open port, no key to distribute, and every session is
logged by AWS:

```bash
aws ssm start-session --target "$(terraform output -raw instance_id)"
```

It needs the
[Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
locally, and — the part that catches people — **`ssm:StartSession` on your own
IAM identity**. Session Manager checks both ends. This module gives the
*instance* `AmazonSSMManagedInstanceCore`, but the *person* opening the shell
needs their own identity-based policy, and no AWS managed policy grants just
that. Without it:

```
AccessDeniedException ... is not authorized to perform: ssm:StartSession
... because no identity-based policy allows the ssm:StartSession action
```

`docs/operator-policy.json` is a least-privilege policy scoped by the `Name` tag
the module sets, so it grants a shell on one course's server and nothing else:

```bash
jq 'del(._comment)' docs/operator-policy.json \
  | sed 's/COURSE-NAME/sc-2026-11/' > /tmp/policy.json

aws iam create-policy --policy-name course-server-operator \
  --policy-document file:///tmp/policy.json

aws iam attach-user-policy --user-name <you> \
  --policy-arn arn:aws:iam::<account-id>:policy/course-server-operator
```

If someone else administers the AWS account, that file is what to send them.

### SSH (when you cannot get that IAM permission)

Attaching an IAM policy to yourself needs IAM rights you may well not have,
while launching the server only needs EC2 rights. If you are in that position,
SSH gets you in with **no extra IAM at all**: a security group and a key pair
are the whole authorisation story.

Fill in the two `ssh_*` arguments of the module block, which the quick-start
above leaves `null`:

      ssh_public_key    = file("~/.ssh/id_ed25519.pub")
      ssh_allowed_cidrs = ["203.0.113.7/32"]  # curl -s https://checkip.amazonaws.com

then:

```bash
terraform apply
$(terraform output -raw ssh_command)     # ssh ubuntu@<the elastic ip>
```

You log in as `ubuntu`, with passwordless `sudo`. Points worth knowing:

- Port 22 exists **only** when `ssh_public_key` is set. The default is `null`,
  which is the no-open-port behaviour above.
- `ssh_allowed_cidrs` has no default on purpose. Port 22 open to the whole
  internet collects continuous brute-force traffic, and that should be a
  decision rather than something you inherit. Terraform refuses the plan if you
  set a key without saying who may reach it. `["0.0.0.0/0"]` is accepted if you
  move between networks and accept the noise — password login is off either way,
  so the key is what protects you.
- It is deliberately a separate list from `allowed_cidrs`: the web interface is
  for participants, a shell is not.
- Pass the **public** half — the file ending in `.pub`. It ends up in the
  Terraform state and in the instance's metadata, both of which already hold
  far more sensitive things, but a private key does not belong in either.
- Connect by IP rather than the `sslip.io` hostname. Both work; the IP is what
  `ssh_command` prints, and it keeps SSH independent of DNS.
- **Decide before the course starts.** Adding or removing the key later changes
  the instance's `key_name`, which AWS can only do by **replacing the
  instance** — the same ~15 minutes of downtime as changing
  `participant_count`. Home directories, LLM spend and the URL survive;
  everyone's session does not. Widening `ssh_allowed_cidrs` is just a security
  group change and is free.

## Running a course

`terraform apply` returns after a minute or two. The server then needs roughly
10–15 minutes to install Docker, pull the course image and start. Follow along:

```bash
aws ssm start-session --target "$(terraform output -raw instance_id)"
# or, with SSH configured:  $(terraform output -raw ssh_command)

sudo tail -f /var/log/course-bootstrap.log    # ends with "bootstrap finished: https://..."
```

The URL is `terraform output url` (`https://<ip-with-dashes>.sslip.io`).
Accounts and passwords are written to `credentials.csv` next to your `infra`
directory — **make sure it is git-ignored** — or read with
`terraform output -raw credentials`.

### Smoke test before participants arrive

Adapt step 6 to your own course's heaviest step.

1. Log in as `user01`. Open the Terminal tab, run `goose`, and ask it something
   that needs a tool, e.g. *"list the files in my home directory"*.
2. Log in as `user02` in a private window. Check that `ls /home/user01` is
   denied, and that `cat /run/course/users.tsv` is denied.
3. From the RStudio terminal, check `curl -s -m 5 http://169.254.169.254/` times
   out or fails.
4. As `user01`, open Posit Assistant and check the LiteLLM provider and the
   course model are available without entering a key.
5. As `user01`, save a file in `~/group_work/group1`; as `user02`, edit and save
   the same file.
6. Run the course's most memory-hungry step in a few accounts at once and watch
   `htop` on the host.

### During the course

On the host ([admin shell](#getting-an-admin-shell)), in `/opt/course`:

```bash
sudo docker compose exec llm-proxy python3 /run/course/create_llm_keys.py report   # LLM spend per account
sudo docker compose logs -f rstudio                                                # account creation, RStudio
sudo docker compose restart rstudio                                                # logs everyone out; homes are kept
```

Tokens and requests per account, from the proxy's request log:

```bash
sudo docker compose exec db psql -U litellm -d litellm -c '
SELECT t.key_alias                          AS account,
       count(*)                             AS requests,
       sum(s.prompt_tokens)                 AS input_tokens,
       sum(s.completion_tokens)             AS output_tokens,
       round(sum(s.spend)::numeric, 2)      AS usd
FROM "LiteLLM_SpendLogs" s
JOIN "LiteLLM_VerificationToken" t ON t.token = s.api_key
GROUP BY t.key_alias
ORDER BY usd DESC;'
```

For a breakdown per day, add `date_trunc('day', s."startTime") AS day` to the
`SELECT` and use `GROUP BY t.key_alias, day ORDER BY day, usd DESC`. The log
records tokens, cost, model and time per request, but not prompts or responses.

To raise a budget, change `llm_budget_per_user_usd`. The account list and the
budget are part of the instance's user data, so `terraform apply` **replaces the
instance**. Home directories, the LLM spend so far and the URL survive (they
live on the separate data volume and the Elastic IP), but everyone is
disconnected for ~15 minutes. That is why `participant_count` includes spares.

### After the course

```bash
terraform destroy
```

This deletes the data volume with all home directories too. Also revoke the
OpenRouter key.

## Things to know

- **Which volume fills up.** The data volume (`data_volume_gb`) is bind-mounted
  as the container's `/home` and `/group_work`, so everything a participant
  saves in their home directory — including packages they install themselves,
  which land in a personal library because accounts cannot write the shared one
  — lands there and survives instance replacement.

  Everything else is the **root** volume (`root_volume_gb`, 100 GiB by default):
  the OS, the Docker images, and — easy to miss — the container's `/tmp`, which
  is where `tempdir()` points. A participant writing a large intermediate object
  to `tempfile()` consumes root-volume space, not their generous home. Nothing
  sets `TMPDIR` to the data volume. For a course with big temporary files, raise
  `root_volume_gb` rather than only `data_volume_gb`.

- **Memory is shared.** Open-source RStudio Server has no per-user limits. The
  RStudio container may use all but 12 GiB of the instance's memory. When it runs
  out, the kernel kills the largest process, normally the R session that caused
  it. Size at ~12–16 GiB per participant.
- **sslip.io** gives a hostname without owning a domain. If its Let's Encrypt
  rate limit is ever exhausted, Caddy falls back to ZeroSSL automatically.
- **goose** runs in `smart_approve` mode, so it asks before risky actions, with
  the light CLI theme to match RStudio's default. Shared settings are in
  `/etc/goose/config.yaml` inside the container; a participant's own
  `~/.config/goose/config.yaml` overrides them. Each account also gets
  `~/.config/goose/.goosehints` (short replies, no wide tables, code in files,
  no package installs); it is written once, so participants can edit it.
- **Posit Assistant** gets the same proxy key and address through a marked block
  in each account's `~/.Renviron` (`LITELLM_API_KEY`, `LITELLM_BASE_URL`), which
  it reads as its LiteLLM provider. goose and Posit Assistant share the account's
  budget.
- **Group work** happens in `/group_work`, with `group1` … `group<group_count>`
  created up front. Every account can read, write and delete everything there, so
  trainers have nothing to manage when groups form; participants can create more
  directories. Each home has a `group_work` shortcut. Like `/home`, it is on the
  data volume.

## Adapting it to a new course

Most courses need nothing but the five required variables. Beyond that:

- **ARM / Graviton** — set `architecture = "arm64"` and a Graviton
  `instance_type` (`r8g`, `m8g`, `c8g`, `t4g`). Typically ~20% cheaper for the
  same memory. The module picks the arm64 Ubuntu AMI and the `aarch64` goose
  build automatically.

  The binding constraint is **your course image**: it must be published for
  `linux/arm64` at the exact tag you pin. Check before you apply, because a
  missing arm64 variant fails ~10 minutes into bootstrap rather than at
  `terraform apply`:

  ```bash
  docker manifest inspect sibswiss/training-singlecell-rstudio:2026.3 \
    | grep architecture
  ```

- **A much lighter course** — drop `instance_type` and `data_volume_gb`.
- **A bigger course image** — raise `root_volume_gb` above 100.
- **No group work** — set `group_count = 0`. `/group_work` is still created and
  writable; there are simply no pre-made `group1…N` directories.
- **A different agent or model** — `goose_version`, `openrouter_model`,
  `llm_model_alias`.
- **Anything structural** (a second instance, GPU, a different proxy) belongs in
  this module behind a variable, not in a fork. Eight divergent copies of a file
  is how this started.

## Repository layout

```
.                          the module itself
├── main.tf                network, IAM, instance, volumes, cloud-init
├── secrets.tf             generated per-account passwords and proxy keys
├── variables.tf           inputs; no default = required on purpose
├── outputs.tf             url, instance_id, shell commands, credentials
├── versions.tf            required_providers only; the caller sets the provider
└── server/                what runs on the instance
    ├── compose.yaml       Caddy, RStudio, LiteLLM, Postgres
    ├── bootstrap.sh       first-boot setup
    ├── Caddyfile
    ├── create_llm_keys.py per-account proxy keys and budgets
    └── rstudio/           the thin layer over the course image
examples/
└── single-cell/           a complete working caller
```

## Provenance

Extracted from the `infra/` directory of
[sib-swiss/single-cell-r-training](https://github.com/sib-swiss/single-cell-r-training),
where it ran the November 2026 course. Changes on extraction: the AWS provider
moved to the caller, course-specific defaults became required variables, and
`credentials.csv` now lands in the calling repository rather than inside the
module checkout.
