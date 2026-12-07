# Variables without a default are REQUIRED, deliberately.
#
# Each of them is either cost-bearing or course-identifying, and a stale default
# is the kind of mistake that stays invisible until it is expensive: the wrong
# course image boots and looks fine, or a 64-vCPU instance runs all weekend.
# Terraform asks rather than guessing.

# --- identity -----------------------------------------------------------------

variable "name" {
  description = <<-EOT
    Name prefix for all AWS resources, one per course RUN, e.g. "sc-2026-11" or
    "proteomics-2027-03". Two concurrent runs must not share a prefix: resource
    names and tags are derived from it.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "name must be 3-32 characters of lowercase letters, digits and hyphens, not starting or ending with a hyphen."
  }
}

variable "availability_zone" {
  description = <<-EOT
    The instance and the data volume must live in the same AZ. It must be inside
    the region configured on the aws provider by the calling repository.
  EOT
  type        = string
  default     = "eu-central-1a"
}

# --- accounts -----------------------------------------------------------------

variable "participant_count" {
  description = <<-EOT
    Number of participant accounts (user01, user02, ...). Include a few spares:
    adding accounts later REPLACES the instance and disconnects everyone for
    roughly 15 minutes.
  EOT
  type        = number

  validation {
    condition     = var.participant_count >= 1 && var.participant_count <= 99
    error_message = "participant_count must be between 1 and 99 (accounts are named user01..user99)."
  }
}

variable "extra_users" {
  description = "Additional named accounts, e.g. for trainers. Same rights as participants."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for u in var.extra_users : can(regex("^[a-z][a-z0-9_-]{1,30}$", u))])
    error_message = "extra_users must be valid Linux usernames: lowercase, starting with a letter."
  }
}

variable "group_count" {
  description = "Shared project directories created up front (/group_work/group1, ...). Every account can use all of them, and create more."
  type        = number
  default     = 4
}

# --- server -------------------------------------------------------------------

variable "instance_type" {
  description = <<-EOT
    Rule of thumb: 12-16 GiB RAM per participant, because open-source RStudio
    Server has no per-user memory limits. r7i.16xlarge = 64 vCPU / 512 GiB,
    which suits ~33 participants running a memory-heavy single-cell workflow.
    A lighter course needs far less.

    No default: this is the main cost decision and it is course-specific.
  EOT
  type        = string
}

variable "architecture" {
  description = <<-EOT
    CPU architecture, in AWS's spelling. Must match instance_type:
    "x86_64" for Intel/AMD families (r7i, m7i, c7i), "arm64" for Graviton
    families (r8g, m8g, c8g, t4g), which are typically ~20% cheaper for the
    same memory.

    Before switching to arm64, check that your rstudio_base_image is published
    for linux/arm64 at the exact tag you pin. A multi-arch ":latest" is not
    enough: a release tag built only for amd64 will fail to pull, and that
    failure happens ~10 minutes into bootstrap, not at terraform apply.

      docker manifest inspect <your-image:tag> | grep architecture
  EOT
  type        = string
  default     = "x86_64"

  validation {
    condition     = contains(["x86_64", "arm64"], var.architecture)
    error_message = "architecture must be \"x86_64\" or \"arm64\"."
  }
}

variable "root_volume_gb" {
  description = "Holds the OS and the Docker images. A large course image needs more."
  type        = number
  default     = 100
}

variable "data_volume_gb" {
  description = "Holds /home, /group_work, the LiteLLM database and the TLS certificates. Survives instance replacement; destroyed by terraform destroy."
  type        = number
  default     = 600
}

variable "allowed_cidrs" {
  description = "Who may reach the web interface (ports 80/443). Narrow this when all participants are on one network."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# --- admin access -------------------------------------------------------------
#
# Two ways in, and you only need one.
#
# SSM Session Manager works out of the box with no open port and no key, but
# the person opening the shell needs ssm:StartSession on their own IAM identity
# (see docs/operator-policy.json). If you cannot get that permission granted,
# SSH is the way in: it needs no extra IAM at all, because a security group and
# a key pair are the whole authorisation story.

variable "ssh_public_key" {
  description = <<-EOT
    An OpenSSH public key, e.g. file("~/.ssh/id_ed25519.pub"). Setting it
    creates a key pair, opens port 22 to ssh_allowed_cidrs, and lets you in as
    the `ubuntu` user:

      $(terraform output -raw ssh_command)

    Leave it null (the default) and no port 22 exists at all; use SSM instead.

    Changing this between applies changes the instance's key_name, which AWS
    can only do by REPLACING the instance. Decide before the course starts.

    Never pass a PRIVATE key here. The public half is the one ending in .pub.
  EOT
  type        = string
  default     = null
}

variable "ssh_allowed_cidrs" {
  description = <<-EOT
    Who may reach port 22. Required when ssh_public_key is set, with no default
    on purpose: port 22 open to the whole internet collects continuous
    brute-force traffic, and that should be a decision rather than something
    you inherit.

    Your current address:  curl -s https://checkip.amazonaws.com
    then pass ["<that>/32"]. Use ["0.0.0.0/0"] only if you move between
    networks and accept the noise - key-only auth still applies either way.
  EOT
  type        = list(string)
  default     = null
}

# --- software -----------------------------------------------------------------

variable "rstudio_base_image" {
  description = <<-EOT
    The course's own RStudio image, which this module layers goose and the
    account setup on top of.

    Pin an exact tag; never ":latest" for a real run. The image is what makes
    the environment reproducible, and a moving tag means participants and
    trainers can end up on different package versions.

    e.g. "sibswiss/training-singlecell-rstudio:2026.3"
  EOT
  type        = string

  validation {
    condition     = can(regex(":", var.rstudio_base_image))
    error_message = "rstudio_base_image must carry an explicit tag, e.g. myorg/myimage:2026.3."
  }
}

variable "goose_version" {
  type    = string
  default = "v1.53.0"
}

variable "litellm_version" {
  type    = string
  default = "v1.102.4"
}

# --- LLM access ---------------------------------------------------------------

variable "openrouter_api_key" {
  description = <<-EOT
    A key made for this course only, with a credit limit set on openrouter.ai of
    roughly participants x llm_budget_per_user_usd plus a margin. It never
    reaches the participants. Prefer TF_VAR_openrouter_api_key in the
    environment over writing it into a tfvars file.
  EOT
  type        = string
  sensitive   = true
}

variable "openrouter_model" {
  description = "OpenRouter model id."
  type        = string
  default     = "deepseek/deepseek-v4.1-flash-1017"
}

variable "llm_model_alias" {
  description = "Model name participants (and goose) see."
  type        = string
  default     = "deepseek-v4.1-flash"
}

variable "llm_budget_per_user_usd" {
  description = "Spend limit per account over the whole course."
  type        = number
  default     = 10
}

variable "llm_rpm_per_user" {
  description = "Requests per minute per account."
  type        = number
  default     = 60
}

# --- outputs ------------------------------------------------------------------

variable "credentials_file" {
  description = <<-EOT
    Where to write the participant hand-out list (url, username, password).
    A relative path resolves against the directory terraform runs in, NOT against
    this module. Set to null to skip the file and read the `credentials` output
    instead. Make sure the path is git-ignored.
  EOT
  type        = string
  default     = "credentials.csv"
}
