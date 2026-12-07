#!/usr/bin/env python3
"""Check the README's claims against the module it documents.

Three claims, each of which has been wrong at least once:

1. "Every value shown is the default" -- compared against variables.tf.
   Required arguments have no default and are skipped, as are values that are
   deliberately illustrative; mark those `# not-a-default`.

2. The usage example lists every variable. One added to variables.tf with no
   line in the example is a gap, not a style choice. A genuinely niche knob
   can opt out with `# readme:skip` on its variable block.

3. Every `terraform output <name>` the README tells people to run resolves to
   a root output declared in the example. Module outputs are NOT root outputs,
   so a missing re-export fails in the reader's terminal and nowhere else.

    check_readme.py [--label README.md] [--readme README.md] \\
        variables.tf snippet/main.tf [...]

--label names the file a human should edit; the snippets are extracted to a
temporary directory, so without it a failure points somewhere nobody can fix.
--readme is the prose scanned for `terraform output` commands.
"""

import os
import re
import sys

VAR_BLOCK = re.compile(r'^variable\s+"([^"]+)"\s*\{', re.M)
DEFAULT = re.compile(r'^\s*default\s*=\s*(.+?)\s*$', re.M)
ASSIGN = re.compile(r'^\s{2}([a-z_][a-z0-9_]*)\s*=\s*(.+?)\s*$')
OUTPUT_DECL = re.compile(r'^output\s+"([^"]+)"', re.M)
OUTPUT_USE = re.compile(
    r"terraform\s+output\s+(?:-raw\s+|-json\s+)?([a-z_][a-z0-9_]*)"
)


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
    label = readme = None
    while args and args[0] in ("--label", "--readme"):
        if args[0] == "--label":
            label, args = args[1], args[2:]
        else:
            readme, args = args[1], args[2:]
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

    # Every `terraform output X` the README hands the reader must resolve to a
    # root output in the example. A module output is not a root output.
    outs_used: set[str] = set()
    outs_declared: set[str] = set()
    if readme:
        outs_used = set(OUTPUT_USE.findall(open(readme).read()))
        for path in args[1:]:
            outs_declared |= set(OUTPUT_DECL.findall(open(path).read()))
        unresolvable = sorted(outs_used - outs_declared)
        if unresolvable:
            print(f"FAIL {label or readme} runs `terraform output` for names "
                  f"the example never declares: {', '.join(unresolvable)}")
            print("  A module's outputs are not root outputs. Re-export each "
                  "in the example:")
            for n in unresolvable:
                print(f'    output "{n}" {{ value = module.course_server.{n} }}')
            return 1

    extra = f", {len(outs_used)} output refs resolve" if readme else ""
    print(f"ok   README defaults match variables.tf ({checked} compared, "
          f"{len(declared)} variables all present{extra})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
