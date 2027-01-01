"""Which build inputs does an offline rebuild of the system need that the embedded system does not bring?

Called by installer/rebind-inputs.nix inside a build:

    python3 rebind-inputs.py EMBEDDED.drv[,EMBEDDED.drv…] PROBE.drv[,PROBE.drv…] > result.json

Reads the .drv files of both build graphs from the store. A derivation of a probe that is not in the
embedded graph has to be built at install time ("specific"). For each specific derivation the result
lists every input that IS in the embedded graph (the image must carry those outputs) and every source
file it reads.
"""
import json
import sys


def parse(path):
    """The first three fields of `Derive([outputs],[inputDrvs],[inputSrcs],…)`."""
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        text = f.read()
    if not text.startswith("Derive("):
        raise SystemExit(f"not a derivation: {path}")
    pos = len("Derive(")

    def value():
        nonlocal pos
        c = text[pos]
        if c == '"':
            pos += 1
            out = []
            while text[pos] != '"':
                if text[pos] == "\\":
                    pos += 1
                out.append(text[pos])
                pos += 1
            pos += 1
            return "".join(out)
        if c in "[(":
            close = "]" if c == "[" else ")"
            pos += 1
            items = []
            while text[pos] != close:
                items.append(value())
                if text[pos] == ",":
                    pos += 1
            pos += 1
            return items
        raise SystemExit(f"unexpected character {c!r} at {pos} in {path}")

    outputs = value()
    pos += 1  # the comma between the fields
    input_drvs = value()
    pos += 1
    input_srcs = value()
    return (
        {o[0]: o[1] for o in outputs},
        {d[0]: d[1] for d in input_drvs},
        input_srcs,
    )


cache = {}


def node(path):
    if path not in cache:
        cache[path] = parse(path)
    return cache[path]


def graph(roots, stop=lambda p: False):
    seen = set()
    todo = [r for r in roots if not stop(r)]
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        todo.extend(d for d in node(p)[1] if d not in seen and not stop(d))
    return seen


embedded = graph(sys.argv[1].split(","))
specific = graph(sys.argv[2].split(","), stop=lambda p: p in embedded)

outputs = {}
sources = set()
for drv in specific:
    _, input_drvs, input_srcs = node(drv)
    sources.update(input_srcs)
    for dep, wanted in input_drvs.items():
        if dep in embedded:
            for name in wanted:
                path = node(dep)[0].get(name, "")
                if path:  # an output without a fixed path cannot be named ahead of its build
                    outputs[(dep, name)] = path

json.dump(
    {
        "embeddedDerivations": len(embedded),
        "specificDerivations": len(specific),
        "outputs": [{"drv": d, "output": o, "path": p} for (d, o), p in sorted(outputs.items(), key=lambda kv: kv[1])],
        "sources": sorted(sources),
    },
    sys.stdout,
    indent=1,
)
