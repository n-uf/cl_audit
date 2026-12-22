#!/usr/bin/env python3
"""The guard's mutation check: is every deny rule of guard.sb.in load-bearing for the self-test?

    python3 -I -B Checks/guard/mutate.py [text]     (all mutants, or those whose words hold `text`)

Takes one thing out of a copy of the profile at a time (a deny rule; one operation of a rule that names several; one name
or path of a rule that lists several) and runs make-guard.sh on the copy, which must end "NOT ok" with a probe that says
"NOT BLOCKED". Every probe stays harmless
when the guard lets it through (see make-guard.sh), so a broken copy touches nothing. It takes a few minutes; run.sh does
not run it. Run it after any change to the profile or the probes.
"""
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
CHECKOUT = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.join(CHECKOUT, "Checks", ".work", "guard")
MUTANTS = os.path.join(WORK, "mutants")
TOKEN = re.compile(r';[^\n]*|#"(?:[^"\\]|\\.)*"|"(?:[^"\\]|\\.)*"|[()]|[^\s();"]+')


def parse(text):
    """The profile's forms: a form is a list, anything else a string (comments dropped)."""
    top, stack = [], []
    for token in TOKEN.findall(text):
        if token.startswith(";"):
            continue
        if token == "(":
            stack.append([])
        elif token == ")":
            form = stack.pop()
            (stack[-1] if stack else top).append(form)
        else:
            (stack[-1] if stack else top).append(token)
    if stack:
        raise SystemExit("mutate: unbalanced profile")
    return top


def write(form):
    return "(" + " ".join(write(x) for x in form) + ")" if isinstance(form, list) else form


def render(forms):
    return "".join(write(f) + "\n" for f in forms)


def mutants(forms):
    """(words, the forms without that) for each thing that can be taken out."""
    for i, form in enumerate(forms):
        if not isinstance(form, list) or not form or form[0] != "deny":
            continue
        operations = [x for x in form[1:] if isinstance(x, str)]
        filters = [x for x in form[1:] if isinstance(x, list)]
        name = " ".join(operations)

        def without(new, at=i):
            return forms[:at] + ([new] if new else []) + forms[at + 1:]

        if len(operations) > 1:
            for op in operations:
                rest = [o for o in operations if o != op]
                first = write(filters[0]) if filters else ""
                more = " …" if len(filters) > 1 else ""
                yield f"the operation {op} of (deny {name} {first}{more})", without(["deny"] + rest + filters)
        if len(filters) > 1:
            for one in filters:
                yield f"(deny {name}) {write(one)}", without(["deny"] + operations + [f for f in filters if f is not one])
        else:
            yield f"(deny {name}{' ' + write(filters[0]) if filters else ''})", without(None)


def run(number, forms):
    """make-guard.sh on a checkout of its own holding this profile: its exit status and what it said."""
    root = os.path.join(MUTANTS, str(number))
    guard = os.path.join(root, "Checks", "guard")
    cache = os.path.join(root, "Checks", ".work", "guard")
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(HERE, guard, ignore=shutil.ignore_patterns("__pycache__"))
    os.makedirs(cache)
    with open(os.path.join(root, "Checks", "run.sh"), "w") as f:
        f.write("#!/bin/sh\n")
    with open(os.path.join(guard, "guard.sb.in"), "w") as f:
        f.write(render(forms))
    for name in ("probe", "probe.stamp"):               # compiled once, by the run of the profile as it is
        kept = os.path.join(WORK, name)
        if os.path.exists(kept):
            shutil.copy2(kept, os.path.join(cache, name))
    done = subprocess.run([os.path.join(guard, "make-guard.sh"), os.path.join(root, "out")], capture_output=True, text=True,
                          timeout=180)
    shutil.rmtree(root, ignore_errors=True)
    return done.returncode, done.stdout + done.stderr


def main(argv):
    with open(os.path.join(HERE, "guard.sb.in")) as f:
        forms = parse(f.read())
    # the profile as it is, rewritten the way the mutants are, must pass: otherwise a red mutant says nothing
    status, said = run(0, forms)
    if status != 0:
        print(said)
        print("mutate: the profile as it is doesn't pass its self-test")
        return 1
    chosen = [(words, f) for words, f in mutants(forms) if not argv or argv[0] in words]
    print(f"| # | Taken out | Self-test | First probe that got through |\n|---|---|---|---|")
    survived = []
    for number, (words, mutant) in enumerate(chosen, 1):
        status, said = run(number, mutant)
        lines = said.splitlines()
        # proof is both: the self-test ran to its "guard: NOT ok" and a probe says something got through. A script that
        # stopped, a probe that couldn't tell or one whose own allowed action failed proves nothing
        through = [line[5:] for line in lines if line.startswith("BAD: NOT BLOCKED")]
        broken = any(line.startswith("BAD: doesn't work: the profile loads") for line in lines)
        finished = any(line.startswith("guard: NOT ok") for line in lines)
        red = status != 0 and finished and bool(through) and not broken
        if not red:
            survived.append(words)
        result = "red" if red else "PROFILE BROKEN" if broken else "NO PROOF"
        cell = lambda text: text.replace("|", "\\|")
        more = f" (+{len(through) - 1})" if len(through) > 1 else ""
        print(f"| {number} | `{cell(words)}` | {result} | {cell(through[0]) if through else ''}{more} |", flush=True)
    shutil.rmtree(MUTANTS, ignore_errors=True)
    print(f"\n{len(chosen)} taken out, {len(chosen) - len(survived)} turned the self-test red, {len(survived)} did not.")
    for words in survived:
        print("NOT PROVEN:", words)
    return 1 if survived or not chosen else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
