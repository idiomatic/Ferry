#!/usr/bin/env python3
"""Code debt, by the measures AGENTS.md's Practice keeps: declarations
nothing uses, files past a length, and the lengths of the docs holding the
spec. Prints what it finds; exits 1 if a declaration is unused or a spec is
over its budget, so a check can stop on it."""

import collections
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
# A file this long is due a split.
LONG = 1600
# The most words each spec may run to.
BUDGETS = {
    "AGENTS.md": 1300,  # a guide, mapping the docs below
    "ARCHITECTURE.md": 2200,  # with how it's built
    "SECURITY.md": 1200,
    "core/README.md": 3300,
    "core/include/README.md": 2700,
    "cli/README.md": 4000,
    "apple/README.md": 4700,
    "apple/macOS/README.md": 3800,
    "apple/iOS/README.md": 500,
    "apple/tvOS/README.md": 2200,
}
# Names a framework calls, not the code.
CALLED = {
    "_", "body", "main", "test", "makeBody", "makeNSView", "updateNSView",
    "makeCoordinator", "animatableData", "effectValue", "callAsFunction",
    "acceptsFirstResponder", "playerViewController", "playerViewControllerShouldDismiss",
    "std_options",
    "format", "CinemathequeApp", "makeUIView", "updateUIView",
    "textFieldShouldReturn", "textFieldDidEndEditing", "placeSubviews",
    "makeUIViewController", "updateUIViewController", "controlTextDidChange",
    "hitTest",
}

files = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "core/src", "cli/src", "apple/Cinematheque"],
                       cwd=root, capture_output=True, text=True, check=True).stdout.split()
code = [f for f in files if f.endswith((".zig", ".swift", ".js"))]
texts = {f: (root / f).read_text() for f in code}
everything = "\n".join(texts.values()) + (root / "core/include/cinematheque.h").read_text()
# Ferry's and Freight's Swift packages, whose protocols the app's
# declarations answer (`LibraryModel`'s `nameYourself`).
kits = [p for d in ("ferry/apple", "freight/apple") for p in (root.parent / d).rglob("*.swift") if ".build" not in p.parts]
everything += "\n".join(p.read_text() for p in kits)
words = collections.Counter(re.findall(r"[A-Za-z_]\w*", everything))

unused = []
for f, text in texts.items():
    for m in re.finditer(r"\b(?:func|var|let|struct|class|enum|fn|const|function)\s+([A-Za-z_]\w*)", text):
        name = m.group(1)
        if words[name] <= 1 and name not in CALLED:
            unused.append(f"{f}:{text.count(chr(10), 0, m.start()) + 1}: {name}")

long = sorted(((t.count("\n"), f) for f, t in texts.items() if t.count("\n") > LONG), reverse=True)
total = sum(t.count("\n") for t in texts.values())
words = {name: len((root / name).read_text().split()) for name in BUDGETS}
over = [f"{name}: {words[name]:,} words (over {BUDGETS[name]:,})" for name in BUDGETS if words[name] > BUDGETS[name]]

print(f"code: {total:,} lines in {len(code)} files; " + ", ".join(f"{n}: {w:,} words" for n, w in words.items()))
for n, f in long:
    print(f"long: {f}: {n:,} lines (over {LONG})")
for u in unused:
    print(f"unused: {u}")
for o in over:
    print(f"over budget: {o}")
sys.exit(1 if unused or over else 0)
