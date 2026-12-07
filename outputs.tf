output "url" {
  description = "Where participants log in."
  value       = local.url
}

output "hostname" {
  description = "The sslip.io hostname the certificate is issued for."
  value       = local.hostname
}

output "instance_id" {
  description = "For admin access: aws ssm start-session --target <instance_id>"
  value       = aws_instance.server.id
}

output "ssm_command" {
  description = "Ready-to-paste admin shell command (needs ssm:StartSession on your IAM identity)."
  value       = "aws ssm start-session --target ${aws_instance.server.id}"
}

output "ssh_command" {
  description = "Ready-to-paste admin shell command over SSH, or null when ssh_public_key is unset."
  value       = local.ssh_enabled ? "ssh ubuntu@${aws_eip.server.public_ip}" : null
}

output "data_volume_id" {
  description = "Holds /home and /group_work. Survives instance replacement; terraform destroy deletes it."
  value       = aws_ebs_volume.data.id
}

output "credentials" {
  description = "Hand-out list, same content as the credentials file. Read with: terraform output -raw credentials"
  value       = local.credentials_csv
  sensitive   = true
}

locals {
  credentials_csv = join("", concat(
    ["url,username,password\n"],
    [for u in local.usernames : "${local.url},${u},${random_password.user[u].result}\n"],
  ))

  # A relative path must resolve against the CALLING repository, not against
  # this module: as a remote module, path.module is a checkout inside
  # .terraform/modules, which is wiped by terraform init.
  credentials_path = var.credentials_file == null ? null : (
    startswith(var.credentials_file, "/")
    ? var.credentials_file
    : "${path.root}/${var.credentials_file}"
  )
}

# Hand-out list for participants. Never commit it: the calling repository's
# .gitignore must cover this path (see examples/single-cell/.gitignore).
resource "local_sensitive_file" "credentials" {
  count = var.credentials_file == null ? 0 : 1

  filename = local.credentials_path
  content  = local.credentials_csv
}
