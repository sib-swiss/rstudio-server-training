#!/usr/bin/env python3
"""Check that values shown in the README match the module's actual defaults.

The README's usage example presents its optional arguments as "values shown are
the defaults". That is a claim about variables.tf. Changing a default there
would otherwise leave the README quietly wrong, which is the failure this repo
keeps trying to design out.

Only arguments that (a) have a default in variables.tf and (b) appear in the
snippet are compared. Required arguments have no default and are skipped; so
are any whose snippet value is deliberately illustrative rather than the
default -- mark those with a trailing `# not-a-default` comment.

    check_defaults.py [--label README.md] variables.tf snippet/main.tf [...]

--label names the file a human should edit. The snippets are extracted to a
temporary directory, so without it a failure points somewhere nobody can fix.
"""

import os
import re
import sys

VAR_BLOCK = re.compile(r'^variable\s+"([^"]+)"\s*\{', re.M)
DEFAULT = re.compile(r'^\s*default\s*=\s*(.+?)\s*$', re.M)
ASSIGN = re.compile(r'^\s{2}([a-z_][a-z0-9_]*)\s*=\s*(.+?)\s*$')


def norm(v: str) -> str:
    """Strip a trailing comment and normalise whitespace for comparison."""
    depth = 0
    for i, ch in enumerate(v):
        if ch == '"':
            depth ^= 1
        elif ch == "#" and not depth:
            v = v[:i]
            break
    return v.strip()


def defaults(path: str) -> tuple[dict[str, str], set[str]]:
    """Return {variable: default} and the set of every variable declared.

    A variable whose block carries `# readme:skip` is left out of both, for
    the rare knob too niche to belong in the usage example.
    """
    text = open(path).read()
    out: dict[str, str] = {}
    declared: set[str] = set()
    marks = [(m.group(1), m.start()) for m in VAR_BLOCK.finditer(text)]
    for i, (name, start) in enumerate(marks):
        end = marks[i + 1][1] if i + 1 < len(marks) else len(text)
        block = text[start:end]
        if "readme:skip" in block:
            continue
        declared.add(name)
        d = DEFAULT.search(block)
        if d:
            out[name] = norm(d.group(1))
    return out, declared


def main() -> int:
    args = sys.argv[1:]
    label = None
    if args and args[0] == "--label":
        label, args = args[1], args[2:]
    if len(args) < 2:
        print(__doc__, file=sys.stderr)
        return 2

    known, declared = defaults(args[0])
    problems = []
    checked = 0
    mentioned: set[str] = set()

    for path in args[1:]:
        # Point the reader at the file they can actually edit.
        where = label or path
        snippet = os.path.basename(os.path.dirname(path)) or path
        in_module = False
        for lineno, raw in enumerate(open(path), 1):
            if re.match(r"^module\s", raw):
                in_module = True
                continue
            if in_module and raw.startswith("}"):
                in_module = False
                continue
            if not in_module or "not-a-default" in raw:
                continue
            m = ASSIGN.match(raw.rstrip("\n"))
            if not m:
                continue
            name, value = m.group(1), norm(m.group(2))
            if name in declared:
                mentioned.add(name)
            if name not in known or value.startswith("var."):
                continue
            checked += 1
            if value != known[name]:
                problems.append(
                    f"  {where} [{snippet} line {lineno}]: {name} = {value}, "
                    f"but variables.tf defaults to {known[name]}"
                )

    if problems:
        print("FAIL README defaults drifted from variables.tf:")
        print("\n".join(problems))
        print("  Either update the README, or mark the line `# not-a-default`.")
        return 1

    # The usage example is meant to list every variable, so a new one added to
    # variables.tf without a line in the README is a gap, not a style choice.
    missing = sorted(declared - mentioned)
    if missing:
        print(f"FAIL {label or 'the usage example'} does not mention: "
              f"{', '.join(missing)}")
        print("  Add each to the example, or mark its variables.tf block "
              "`# readme:skip`.")
        return 1

    print(f"ok   README defaults match variables.tf ({checked} compared, "
          f"{len(declared)} variables all present)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
