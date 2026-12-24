#!/usr/bin/env python3
"""Print the parts of packages/Containerfile that build one package: the preamble before the first
FROM, the package's stages (<pkg>, <pkg>-build) and every stage they build FROM or COPY --from,
recursively. package-hash.sh hashes this instead of the whole file, so editing one package's
stage does not rebuild the others. Then one 'CONTEXT <path>' line per build-context path those
stages COPY, whose files package-hash.sh hashes too."""
import re
import sys

path, pkg = sys.argv[1], sys.argv[2]
preamble, stages, order = [], {}, []
current, pending = None, []
for line in open(path, encoding="utf-8"):
    # Blank and comment lines go with the next instruction, so a stage's header comment is its own.
    if not line.strip() or line.lstrip().startswith("#"):
        pending.append(line)
        continue
    m = re.match(r"\s*FROM\s+(\S+)(?:\s+AS\s+(\S+))?", line, re.I)
    if m:
        current = m.group(2) or f"<unnamed {len(order)}>"
        stages[current] = {"text": [], "deps": set()}
        order.append(current)
        if m.group(1) in stages:
            stages[current]["deps"].add(m.group(1))
    target = preamble if current is None else stages[current]["text"]
    target.extend(pending)
    pending = []
    target.append(line)
    if current is None:
        continue
    for dep in re.findall(r"--from=([^\s,]+)", line):
        stages[current]["deps"].add(dep)

wanted, todo = set(), [s for s in (pkg, f"{pkg}-build") if s in stages]
if pkg not in stages:
    sys.exit(f"no stage named {pkg} in {path}")
while todo:
    name = todo.pop()
    if name in wanted or name not in stages:
        continue
    wanted.add(name)
    todo.extend(stages[name]["deps"])

sys.stdout.write("".join(preamble))
for name in order:
    if name in wanted:
        sys.stdout.write("".join(stages[name]["text"]))
context = set()
for name in wanted:
    for line in stages[name]["text"]:
        words = line.split()
        if not words or words[0].upper() not in ("COPY", "ADD"):
            continue
        args = [w for w in words[1:] if not w.startswith("--")]
        if any(w.startswith("--from=") for w in words[1:]) or len(args) < 2:
            continue
        context.update(args[:-1])
for p in sorted(context):
    print(f"CONTEXT {p}")
