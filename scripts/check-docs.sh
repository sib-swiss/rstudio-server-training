#!/usr/bin/env bash
# Validate every HCL block in README.md as a real Terraform configuration.
#
# Exists because the quick-start snippet shipped referencing
# var.openrouter_api_key without declaring it, so the first thing anyone
# copy-pasted failed. A documented example that is never run is just a claim.
#
#   ./scripts/check-docs.sh

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Split README.md into one directory per ```hcl block.
awk -v out="$work" '
  /^```hcl$/ { n++; f = sprintf("%s/snippet%02d", out, n); system("mkdir -p " f); inblock = 1; next }
  /^```$/    { inblock = 0; next }
  inblock    { print > (f "/main.tf") }
' "$repo/README.md"

shopt -s nullglob
dirs=("$work"/snippet*)
if [ ${#dirs[@]} -eq 0 ]; then
  echo "no hcl blocks found in README.md - did the fences change?" >&2
  exit 1
fi

status=0
for d in "${dirs[@]}"; do
  name="$(basename "$d")"

  # Point any module source at this checkout: the tagged release the README
  # advertises may not exist yet, and we want to test THIS code anyway.
  sed -i.bak -E "s|source = \"github.com/[^\"]+\"|source = \"$repo\"|" "$d/main.tf"
  rm -f "$d/main.tf.bak"

  if ! out="$( cd "$d" && terraform init -backend=false -input=false 2>&1 )"; then
    echo "FAIL $name: terraform init"
    echo "$out" | sed 's/^/    /'
    status=1
    continue
  fi

  if ! out="$( cd "$d" && terraform validate 2>&1 )"; then
    echo "FAIL $name: terraform validate"
    echo "$out" | sed 's/^/    /'
    status=1
    continue
  fi

  echo "ok   $name ($(wc -l < "$d/main.tf" | tr -d ' ') lines)"
done

# The README presents the optional arguments as "values shown are the
# defaults". That is a claim about variables.tf, so check it rather than
# trust it: a default changed there would otherwise leave the README quietly
# lying.
if ! python3 "$repo/scripts/check_readme.py" \
     --label README.md --readme "$repo/README.md" \
     "$repo/variables.tf" "$work"/snippet*/main.tf; then
  status=1
fi

exit $status
