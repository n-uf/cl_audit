#!/usr/bin/env python3
"""Swift 6 DAG strongly connected component and nonisolated(unsafe) ratchet.

Scans Sources/**/*.swift, strips Swift comments and string literals accurately,
computes directed file-level and type-level reference graphs, runs iterative
Tarjan's SCC algorithm, and enforces monotonic ratchet ceilings.
"""

from __future__ import annotations

import argparse
import contextlib
import io
import json
import re
import sys
import tempfile
from collections import defaultdict
from pathlib import Path
from typing import Any

# Ratchet ceilings measured after taking the settings model and the Dock icon
# installer out of type cycles: each runner asks its window through a small host
# protocol of its own, the waiting alert reads SwitchPhase, and DockIconSync
# stands above Installer, AccountRemoval and DockManager. SwitchMarker,
# LegacyCleanup and what opens Claude (OpenClaude) have files of their own, so
# the readers and engines no longer reach the screens.
# Then the flows on a profile's sessions (backup, side files, re-point, restore,
# the default-profile move) were laid one above the other, over SessionsSupport,
# SessionsPathRules, FlowGate and SessionsReceipts; the capacity card, the stats
# and the shared readings left their cycles too, and so did the agent, the
# settings model and the dashboard's model with what they share (AgentDelegate,
# LauncherTypes, FirstRunLogic, RemovalWatch, MenuBarOrder have files of their
# own). What is left is around the profiles' store, their folders and the switch.
# No nonisolated(unsafe) is left, and none comes back.
# Lower the other two as cycles are removed; never raise any.
CEILING_FILE_SCC = 23
CEILING_TYPE_SCC = 4
CEILING_NONISOLATED_UNSAFE = 0

TYPE_DECL_KEYWORDS = frozenset(
    {"struct", "enum", "class", "actor", "protocol", "typealias"}
)
INVALID_PREV_TOKENS = frozenset(
    {
        "import",
        ".",
        ":",
        "->",
        "=",
        ",",
        "var",
        "let",
        "func",
        "init",
        "subscript",
        "case",
        "as",
        "is",
        "@",
        "#",
    }
)
INVALID_TYPE_NAMES = frozenset(
    {
        "func",
        "var",
        "let",
        "subscript",
        "init",
        "deinit",
        "override",
        "private",
        "public",
        "internal",
        "fileprivate",
        "package",
        "open",
        "static",
        "final",
        "class",
        "struct",
        "enum",
        "actor",
        "protocol",
        "typealias",
        "extension",
        "where",
        "import",
        "return",
        "if",
        "else",
        "for",
        "while",
        "switch",
        "case",
        "default",
        "in",
    }
)

NONISOLATED_UNSAFE_RE = re.compile(r"(?<![A-Za-z0-9_])nonisolated\s*\(\s*unsafe\s*\)")
IDENT_RE = re.compile(r"(?<![A-Za-z0-9_])[A-Za-z_][A-Za-z0-9_]*(?![A-Za-z0-9_])")
TOKEN_RE = re.compile(
    r"`[A-Za-z_][A-Za-z0-9_]*`|[A-Za-z_][A-Za-z0-9_]*|->|\n|[{}()\[\]:;,.=@#&]"
)


def strip_swift_comments_and_strings(text: str) -> str:
    """Strip Swift comments, strings, and extended regex literals while preserving newlines.

    Handles:
      - // line comments
      - nested /* ... /* ... */ ... */ block comments
      - standard "..." strings with escapes and \\(...) interpolations
      - multiline \"\"\"...\"\"\" strings with escapes and \\(...) interpolations
      - raw strings #"..."#, ##"..."##, #\"\"\"# (single-line), #\"\"\"...\"\"\"# (multiline)
        with \\#(...) interpolations
      - extended regex literals #/.../#, ##/.../## (single-line and multiline)

    Raises ValueError on unterminated comments, strings, interpolations, or
    extended regex literals.
    """
    out: list[str] = []
    i = 0
    n = len(text)
    # mode: "code" or "string"
    mode = "code"
    is_multiline = False
    hashes = 0
    # Stack of enclosing strings while inside an interpolation:
    # each entry is [is_multiline, hashes, paren_depth]
    interp_stack: list[list[Any]] = []

    while i < n:
        if mode == "code":
            ch = text[i]
            # Line comment
            if ch == "/" and i + 1 < n and text[i + 1] == "/":
                out.append("  ")
                i += 2
                while i < n and text[i] != "\n":
                    out.append(" ")
                    i += 1
                continue

            # Nested block comment
            if ch == "/" and i + 1 < n and text[i + 1] == "*":
                depth = 1
                out.append("  ")
                i += 2
                while i < n and depth > 0:
                    if text[i] == "/" and i + 1 < n and text[i + 1] == "*":
                        depth += 1
                        out.append("  ")
                        i += 2
                    elif text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                        depth -= 1
                        out.append("  ")
                        i += 2
                    elif text[i] == "\n":
                        out.append("\n")
                        i += 1
                    else:
                        out.append(" ")
                        i += 1
                if depth > 0:
                    raise ValueError("Unterminated block comment")
                continue

            # Extended regex literal (#/.../#) or raw/standard string literal
            if ch == "#" or ch == '"':
                j = i
                while j < n and text[j] == "#":
                    j += 1
                h_count = j - i
                if h_count > 0 and j < n and text[j] == "/":
                    out.append(" " * (h_count + 1))
                    i = j + 1
                    closing_hashes = "#" * h_count
                    closed = False
                    while i < n:
                        if (
                            text[i] == "/"
                            and text[i + 1 : i + 1 + h_count] == closing_hashes
                        ):
                            out.append(" " * (1 + h_count))
                            i += 1 + h_count
                            closed = True
                            break
                        out.append("\n" if text[i] == "\n" else " ")
                        i += 1
                    if not closed:
                        raise ValueError("Unterminated extended regex literal")
                    continue
                if j < n and text[j] == '"':
                    if text[j : j + 3] == '"""':
                        k = j + 3
                        while k < n and text[k] in (" ", "\t", "\r"):
                            k += 1
                        if k < n and text[k] == "\n":
                            out.append(" " * (h_count + 3))
                            i = j + 3
                            mode = "string"
                            is_multiline = True
                            hashes = h_count
                            continue
                    out.append(" " * (h_count + 1))
                    i = j + 1
                    mode = "string"
                    is_multiline = False
                    hashes = h_count
                    continue
                if h_count > 0:
                    out.append("#" * h_count)
                    i = j
                    continue

            # Track parens if currently inside a string interpolation
            if interp_stack:
                if ch == "(":
                    interp_stack[-1][2] += 1
                    out.append("(")
                    i += 1
                    continue
                if ch == ")":
                    if interp_stack[-1][2] == 0:
                        saved_multiline, saved_hashes, _ = interp_stack.pop()
                        out.append(" ")
                        i += 1
                        mode = "string"
                        is_multiline = saved_multiline
                        hashes = saved_hashes
                        continue
                    interp_stack[-1][2] -= 1
                    out.append(")")
                    i += 1
                    continue

            out.append(ch)
            i += 1
        else:
            # Inside a string literal
            ch = text[i]
            if ch == "\\" and text[i + 1 : i + 1 + hashes] == "#" * hashes:
                k = i + 1 + hashes
                if k < n and text[k] == "(":
                    # Enter string interpolation
                    out.append(" " * (k + 1 - i))
                    i = k + 1
                    interp_stack.append([is_multiline, hashes, 0])
                    mode = "code"
                    continue
                # Regular escape sequence
                out.append(" " * (k - i))
                i = k
                if i < n:
                    if not is_multiline and text[i] == "\n":
                        raise ValueError("Unterminated single-line string literal")
                    out.append("\n" if text[i] == "\n" else " ")
                    i += 1
                continue

            if is_multiline:
                if (
                    ch == '"'
                    and text[i : i + 3] == '"""'
                    and text[i + 3 : i + 3 + hashes] == "#" * hashes
                ):
                    out.append(" " * (3 + hashes))
                    i += 3 + hashes
                    mode = "code"
                    continue
                out.append("\n" if ch == "\n" else " ")
                i += 1
            else:
                if ch == '"' and text[i + 1 : i + 1 + hashes] == "#" * hashes:
                    out.append(" " * (1 + hashes))
                    i += 1 + hashes
                    mode = "code"
                    continue
                if ch == "\n":
                    raise ValueError("Unterminated single-line string literal")
                out.append(" ")
                i += 1

    if mode != "code" or interp_stack:
        raise ValueError("Unterminated string literal or interpolation")

    return "".join(out)


def extract_top_level_types_and_scopes(
    stripped: str,
) -> tuple[list[str], dict[str, set[str]]]:
    """Extract top-level type declarations and identifier tokens per type scope.

    Returns:
      - declared_types: sorted unique list of top-level declared type names
      - scope_tokens: mapping from type name (declaration or extension) to the
        set of identifier tokens referenced inside its header and body
    """
    tokens = TOKEN_RE.findall(stripped)
    declared: list[str] = []
    declared_set: set[str] = set()
    scope_tokens: dict[str, set[str]] = defaultdict(set)

    brace_depth = 0
    paren_depth = 0
    bracket_depth = 0

    # Active top-level scope being recorded:
    # ("body", owner_name, waiting_for_open_brace) or ("typealias", owner_name)
    active_kind: str | None = None
    active_owner: str | None = None
    waiting_for_brace = False
    prev_sig_tok: str | None = None

    idx = 0
    total = len(tokens)
    while idx < total:
        tok = tokens[idx]

        if tok == "\n":
            if brace_depth == 0 and paren_depth == 0 and bracket_depth == 0:
                if active_kind == "typealias":
                    nxt = idx + 1
                    while nxt < total and tokens[nxt] == "\n":
                        nxt += 1
                    nxt_tok = tokens[nxt] if nxt < total else None
                    if prev_sig_tok not in ("=", "&") and nxt_tok != "&":
                        active_kind = None
                        active_owner = None
                if active_kind != "typealias" or prev_sig_tok not in ("=", "&"):
                    prev_sig_tok = None
            idx += 1
            continue

        if tok == "{":
            brace_depth += 1
            if active_kind == "body" and waiting_for_brace and brace_depth == 1:
                waiting_for_brace = False
            prev_sig_tok = tok
            idx += 1
            continue

        if tok == "}":
            brace_depth = max(0, brace_depth - 1)
            if active_kind == "body" and not waiting_for_brace and brace_depth == 0:
                active_kind = None
                active_owner = None
            prev_sig_tok = tok
            idx += 1
            continue

        if tok == "(":
            paren_depth += 1
            prev_sig_tok = tok
            idx += 1
            continue
        if tok == ")":
            paren_depth = max(0, paren_depth - 1)
            prev_sig_tok = tok
            idx += 1
            continue
        if tok == "[":
            bracket_depth += 1
            prev_sig_tok = tok
            idx += 1
            continue
        if tok == "]":
            bracket_depth = max(0, bracket_depth - 1)
            prev_sig_tok = tok
            idx += 1
            continue

        if tok == ";" and brace_depth == 0 and paren_depth == 0 and bracket_depth == 0:
            if active_kind == "typealias":
                active_kind = None
                active_owner = None
            prev_sig_tok = tok
            idx += 1
            continue

        # Check for top-level type declaration or extension
        if (
            brace_depth == 0
            and paren_depth == 0
            and bracket_depth == 0
            and not tok.startswith("`")
            and prev_sig_tok not in INVALID_PREV_TOKENS
        ):
            if tok in TYPE_DECL_KEYWORDS:
                # Look ahead to next non-newline token for type name
                nxt = idx + 1
                while nxt < total and tokens[nxt] == "\n":
                    nxt += 1
                if nxt < total:
                    raw_name = tokens[nxt]
                    clean_name = raw_name.strip("`")
                    if (
                        IDENT_RE.fullmatch(clean_name)
                        and clean_name not in INVALID_TYPE_NAMES
                    ):
                        if clean_name not in declared_set:
                            declared_set.add(clean_name)
                            declared.append(clean_name)
                        if tok == "typealias":
                            active_kind = "typealias"
                            active_owner = clean_name
                            waiting_for_brace = False
                        else:
                            active_kind = "body"
                            active_owner = clean_name
                            waiting_for_brace = True
                        prev_sig_tok = raw_name
                        idx = nxt + 1
                        continue
            elif tok == "extension":
                nxt = idx + 1
                while nxt < total and tokens[nxt] == "\n":
                    nxt += 1
                if nxt < total:
                    raw_name = tokens[nxt]
                    clean_name = raw_name.strip("`")
                    if (
                        IDENT_RE.fullmatch(clean_name)
                        and clean_name not in INVALID_TYPE_NAMES
                    ):
                        active_kind = "body"
                        active_owner = clean_name
                        waiting_for_brace = True
                        prev_sig_tok = raw_name
                        idx = nxt + 1
                        continue

        # Record identifier references for the active scope
        if active_owner is not None:
            clean_tok = tok.strip("`")
            if IDENT_RE.fullmatch(clean_tok):
                scope_tokens[active_owner].add(clean_tok)

        prev_sig_tok = tok
        idx += 1

    return sorted(declared), scope_tokens


def tarjan_scc(graph: dict[str, set[str]]) -> list[list[str]]:
    """Iterative (non-recursive) Tarjan's strongly connected components algorithm.

    Returns SCCs sorted by descending size, then lexicographically by members.
    """
    index_counter = 0
    indices: dict[str, int] = {}
    lowlink: dict[str, int] = {}
    on_stack: set[str] = set()
    stack: list[str] = []
    sccs: list[list[str]] = []

    nodes = sorted(graph.keys())
    adj = {u: sorted(graph[u]) for u in nodes}

    for start in nodes:
        if start in indices:
            continue

        indices[start] = index_counter
        lowlink[start] = index_counter
        index_counter += 1
        stack.append(start)
        on_stack.add(start)

        # Call stack frames: [node, neighbor_index]
        call_stack: list[list[Any]] = [[start, 0]]

        while call_stack:
            u, ni = call_stack[-1]
            neighbors = adj[u]
            if ni < len(neighbors):
                call_stack[-1][1] = ni + 1
                v = neighbors[ni]
                if v not in indices:
                    indices[v] = index_counter
                    lowlink[v] = index_counter
                    index_counter += 1
                    stack.append(v)
                    on_stack.add(v)
                    call_stack.append([v, 0])
                elif v in on_stack:
                    if indices[v] < lowlink[u]:
                        lowlink[u] = indices[v]
            else:
                call_stack.pop()
                if lowlink[u] == indices[u]:
                    comp: list[str] = []
                    while True:
                        w = stack.pop()
                        on_stack.remove(w)
                        comp.append(w)
                        if w == u:
                            break
                    comp.sort()
                    sccs.append(comp)
                if call_stack:
                    parent = call_stack[-1][0]
                    if lowlink[u] < lowlink[parent]:
                        lowlink[parent] = lowlink[u]

    sccs.sort(key=lambda c: (-len(c), c))
    return sccs


def compute_greedy_type_cuts(
    type_graph: dict[str, set[str]],
    type_to_files: dict[str, list[str]],
    limit: int = 10,
) -> list[dict[str, Any]]:
    """Iteratively pick the single type whose outgoing-edge removal reduces
    type_max_scc the most, breaking ties deterministically.
    """
    working: dict[str, set[str]] = {u: set(vs) for u, vs in type_graph.items()}
    cuts: list[dict[str, Any]] = []

    for step in range(1, limit + 1):
        sccs = tarjan_scc(working)
        if not sccs:
            break
        base_max = len(sccs[0])
        if base_max <= 1:
            break

        # Candidates are nodes with outgoing edges in any SCC of size == base_max
        largest_sccs = [c for c in sccs if len(c) == base_max]
        candidates: list[tuple[str, set[str]]] = []
        for comp in largest_sccs:
            comp_set = set(comp)
            for node in comp:
                if working[node]:
                    candidates.append((node, comp_set))

        if not candidates:
            break

        best_key: tuple[int, int, int, str] | None = None
        best_choice: tuple[str, int, int, int] | None = None

        for node, comp_set in candidates:
            saved = working[node]
            in_scc_out = len(saved & comp_set)
            working[node] = set()
            new_sccs = tarjan_scc(working)
            new_max = len(new_sccs[0]) if new_sccs else 0
            # Total nodes in SCCs > 1 as a secondary progress tie-breaker
            new_cyclic_nodes = sum(len(c) for c in new_sccs if len(c) > 1)
            working[node] = saved

            reduction = base_max - new_max
            # Minimize: (-reduction, new_cyclic_nodes, -in_scc_out, node)
            key = (-reduction, new_cyclic_nodes, -in_scc_out, node)
            if best_key is None or key < best_key:
                best_key = key
                best_choice = (node, new_max, reduction, len(saved))

        if best_choice is None:
            break

        chosen, after_max, reduction, edges_removed = best_choice
        working[chosen] = set()
        cuts.append(
            {
                "step": step,
                "type": chosen,
                "files": type_to_files.get(chosen, []),
                "before_max_scc": base_max,
                "after_max_scc": after_max,
                "reduction": reduction,
                "outgoing_edges_removed": edges_removed,
            }
        )

    return cuts


def analyze_repo(root: Path) -> dict[str, Any]:
    """Analyze Sources/**/*.swift under root and return full metrics and diagnostics."""
    sources_dir = root / "Sources"
    if not sources_dir.is_dir():
        raise FileNotFoundError(f"Missing Sources directory: {sources_dir}")

    swift_files = sorted(
        (p for p in sources_dir.rglob("*.swift") if p.is_file()),
        key=lambda p: p.relative_to(sources_dir).as_posix(),
    )
    if not swift_files:
        raise ValueError(f"No .swift files found in {sources_dir}")

    file_stripped: dict[str, str] = {}
    file_tokens: dict[str, set[str]] = {}
    file_declared_types: dict[str, list[str]] = {}
    type_to_files: dict[str, list[str]] = defaultdict(list)
    combined_scope_tokens: dict[str, set[str]] = defaultdict(set)
    nonisolated_by_file: dict[str, int] = {}

    for path in swift_files:
        name = path.relative_to(sources_dir).as_posix()
        raw = path.read_text(encoding="utf-8")
        try:
            stripped = strip_swift_comments_and_strings(raw)
        except ValueError as exc:
            raise ValueError(f"{name}: {exc}") from exc
        file_stripped[name] = stripped
        file_tokens[name] = set(IDENT_RE.findall(stripped))

        declared, scopes = extract_top_level_types_and_scopes(stripped)
        file_declared_types[name] = declared
        for t in declared:
            type_to_files[t].append(name)
        for owner, toks in scopes.items():
            combined_scope_tokens[owner].update(toks)

        count = len(NONISOLATED_UNSAFE_RE.findall(stripped))
        if count > 0:
            nonisolated_by_file[name] = count

    all_types = set(type_to_files.keys())

    # Build directed file-level reference graph (ignoring self-edges)
    file_graph: dict[str, set[str]] = {
        p.relative_to(sources_dir).as_posix(): set() for p in swift_files
    }
    for fname, toks in file_tokens.items():
        own_types = set(file_declared_types[fname])
        referenced_types = (toks & all_types) - own_types
        for t in referenced_types:
            for target_file in type_to_files[t]:
                if target_file != fname:
                    file_graph[fname].add(target_file)

    # Build directed type-level reference graph (ignoring self-edges)
    type_graph: dict[str, set[str]] = {t: set() for t in sorted(all_types)}
    for t in all_types:
        refs = combined_scope_tokens.get(t, set()) & all_types
        refs.discard(t)
        type_graph[t] = refs

    file_sccs = tarjan_scc(file_graph)
    type_sccs = tarjan_scc(type_graph)

    file_max_scc = len(file_sccs[0]) if file_sccs else 0
    type_max_scc = len(type_sccs[0]) if type_sccs else 0
    nonisolated_unsafe = sum(nonisolated_by_file.values())

    greedy_cuts = compute_greedy_type_cuts(type_graph, type_to_files, limit=10)

    nonisolated_sorted = dict(
        sorted(nonisolated_by_file.items(), key=lambda kv: (-kv[1], kv[0]))
    )

    return {
        "swift_file_count": len(swift_files),
        "top_level_type_count": len(all_types),
        "metrics": {
            "file_max_scc": file_max_scc,
            "type_max_scc": type_max_scc,
            "nonisolated_unsafe": nonisolated_unsafe,
        },
        "largest_file_scc": {
            "size": file_max_scc,
            "members": file_sccs[0] if file_sccs else [],
        },
        "largest_type_scc": {
            "size": type_max_scc,
            "members": type_sccs[0] if type_sccs else [],
        },
        "greedy_cuts": greedy_cuts,
        "nonisolated_unsafe_by_file": nonisolated_sorted,
    }


def evaluate_ceilings(
    metrics: dict[str, int],
    ceilings: dict[str, int],
) -> tuple[bool, list[dict[str, Any]]]:
    """Compare measured metrics against ceilings."""
    rows: list[dict[str, Any]] = []
    passed = True
    for key in ("file_max_scc", "type_max_scc", "nonisolated_unsafe"):
        current = metrics[key]
        ceiling = ceilings[key]
        headroom = ceiling - current
        ok = current <= ceiling
        if not ok:
            passed = False
        rows.append(
            {
                "metric": key,
                "current": current,
                "ceiling": ceiling,
                "headroom": headroom,
                "ok": ok,
            }
        )
    return passed, rows


def print_summary_table(rows: list[dict[str, Any]]) -> None:
    print(f"{'metric':<20} | {'current':>7} | {'ceiling':>7} | {'headroom':>8} | status")
    print(f"{'-' * 20}-+-{'-' * 7}-+-{'-' * 7}-+-{'-' * 8}-+-------")
    for r in rows:
        status = "PASS" if r["ok"] else "FAIL"
        headroom_str = f"{r['headroom']:+d}" if r["headroom"] != 0 else "0"
        print(
            f"{r['metric']:<20} | {r['current']:>7} | {r['ceiling']:>7} | {headroom_str:>8} | {status}"
        )


def print_report(result: dict[str, Any], rows: list[dict[str, Any]]) -> None:
    print(
        f"Scanned {result['swift_file_count']} Swift files "
        f"({result['top_level_type_count']} top-level types)"
    )
    print()
    print_summary_table(rows)
    print()

    f_scc = result["largest_file_scc"]
    f_sample = ", ".join(f_scc["members"][:12])
    f_more = f" (+{f_scc['size'] - 12} more)" if f_scc["size"] > 12 else ""
    print(f"Largest file SCC (size {f_scc['size']}): {f_sample}{f_more}")

    t_scc = result["largest_type_scc"]
    t_sample = ", ".join(t_scc["members"][:12])
    t_more = f" (+{t_scc['size'] - 12} more)" if t_scc["size"] > 12 else ""
    print(f"Largest type SCC (size {t_scc['size']}): {t_sample}{t_more}")

    print()
    print("Top-10 greedy single-type cuts:")
    cuts = result["greedy_cuts"]
    if not cuts:
        print("  (none - type graph is already acyclic)")
    else:
        for c in cuts:
            files_str = ", ".join(c["files"]) if c["files"] else "?"
            print(
                f"  {c['step']:>2}. {c['type']} ({files_str}): "
                f"type_max_scc {c['before_max_scc']} -> {c['after_max_scc']} "
                f"(-{c['reduction']}, {c['outgoing_edges_removed']} out-edges removed)"
            )

    print()
    print("nonisolated(unsafe) by file:")
    by_file = result["nonisolated_unsafe_by_file"]
    if not by_file:
        print("  (none)")
    else:
        for fname, cnt in by_file.items():
            print(f"  {cnt:>3}  {fname}")


def run_self_test() -> int:
    """Run isolated self-tests covering all ratchet invariants."""
    failures: list[str] = []

    def assert_eq(label: str, actual: Any, expected: Any) -> None:
        if actual != expected:
            failures.append(f"{label}: expected {expected!r}, got {actual!r}")

    def run_cli_with_ceilings(
        argv: list[str],
        *,
        file_ceiling: int,
        type_ceiling: int,
        nonisolated_ceiling: int,
    ) -> tuple[int, str, str]:
        global CEILING_FILE_SCC, CEILING_TYPE_SCC, CEILING_NONISOLATED_UNSAFE
        saved = (CEILING_FILE_SCC, CEILING_TYPE_SCC, CEILING_NONISOLATED_UNSAFE)
        out_buf = io.StringIO()
        err_buf = io.StringIO()
        try:
            CEILING_FILE_SCC = file_ceiling
            CEILING_TYPE_SCC = type_ceiling
            CEILING_NONISOLATED_UNSAFE = nonisolated_ceiling
            with (
                contextlib.redirect_stdout(out_buf),
                contextlib.redirect_stderr(err_buf),
            ):
                rc = main(argv)
        finally:
            CEILING_FILE_SCC, CEILING_TYPE_SCC, CEILING_NONISOLATED_UNSAFE = saved
        return rc, out_buf.getvalue(), err_buf.getvalue()

    # (a) Acyclic graph passes with file_max_scc == 1, type_max_scc == 1, nonisolated_unsafe == 0
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "A.swift").write_text("struct Alpha {}\n", encoding="utf-8")
        (src / "B.swift").write_text(
            "struct Beta { let a: Alpha }\n", encoding="utf-8"
        )
        (src / "C.swift").write_text(
            "struct Gamma { let b: Beta }\n", encoding="utf-8"
        )
        res = analyze_repo(root)
        assert_eq("(a) file_max_scc", res["metrics"]["file_max_scc"], 1)
        assert_eq("(a) type_max_scc", res["metrics"]["type_max_scc"], 1)
        assert_eq("(a) nonisolated_unsafe", res["metrics"]["nonisolated_unsafe"], 0)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--check"],
            file_ceiling=1,
            type_ceiling=1,
            nonisolated_ceiling=0,
        )
        assert_eq("(a) within-ceiling --check exits 0", rc, 0)

    # (b) Planted 3-file/3-type cycle tests file_max_scc and type_max_scc ceilings
    # separately through main(), plus --report/--json exit codes with and without --check
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "A.swift").write_text(
            "struct Alpha { let b: Beta }\n", encoding="utf-8"
        )
        (src / "B.swift").write_text(
            "struct Beta { let c: Gamma }\n", encoding="utf-8"
        )
        (src / "C.swift").write_text(
            "struct Gamma { let a: Alpha }\n", encoding="utf-8"
        )
        res = analyze_repo(root)
        assert_eq("(b) file_max_scc", res["metrics"]["file_max_scc"], 3)
        assert_eq("(b) type_max_scc", res["metrics"]["type_max_scc"], 3)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--check"],
            file_ceiling=2,
            type_ceiling=10,
            nonisolated_ceiling=10,
        )
        assert_eq("(b) file_max_scc breach exits 1", rc, 1)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--check"],
            file_ceiling=10,
            type_ceiling=2,
            nonisolated_ceiling=10,
        )
        assert_eq("(b) type_max_scc breach exits 1", rc, 1)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--report"],
            file_ceiling=2,
            type_ceiling=2,
            nonisolated_ceiling=0,
        )
        assert_eq("(b) --report alone on breach exits 0", rc, 0)
        rc, json_out, _ = run_cli_with_ceilings(
            ["--root", str(root), "--json"],
            file_ceiling=2,
            type_ceiling=2,
            nonisolated_ceiling=0,
        )
        assert_eq("(b) --json alone on breach exits 0", rc, 0)
        assert_eq("(b) --json passed is false", json.loads(json_out)["passed"], False)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--report", "--check"],
            file_ceiling=2,
            type_ceiling=2,
            nonisolated_ceiling=0,
        )
        assert_eq("(b) --report --check on breach exits 1", rc, 1)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--json", "--check"],
            file_ceiling=2,
            type_ceiling=2,
            nonisolated_ceiling=0,
        )
        assert_eq("(b) --json --check on breach exits 1", rc, 1)

    # (c) Planted nonisolated(unsafe) fails a ceiling of 0 separately through main()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "A.swift").write_text(
            "struct Alpha { nonisolated(unsafe) static var x = 1 }\n",
            encoding="utf-8",
        )
        res = analyze_repo(root)
        assert_eq("(c) nonisolated_unsafe", res["metrics"]["nonisolated_unsafe"], 1)
        rc, _, _ = run_cli_with_ceilings(
            ["--root", str(root), "--check"],
            file_ceiling=10,
            type_ceiling=10,
            nonisolated_ceiling=0,
        )
        assert_eq("(c) nonisolated_unsafe breach exits 1", rc, 1)

    # (d) Comments (//, nested /* /* */ */), standard/multiline/raw strings (including #"""#),
    # and extended regex literals produce zero false positives while preserving real code after them
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "Foo.swift").write_text(
            "struct Foo {\n"
            "  // Bar nonisolated(unsafe)\n"
            "  /* outer /* inner Bar nonisolated(unsafe) */ still comment Bar */\n"
            '  let s1 = "Bar \\"nonisolated(unsafe)\\" \\\\ Bar"\n'
            '  let s2 = """\n'
            "    Bar nonisolated(unsafe)\n"
            '    """\n'
            '  let s3 = #"Bar "nonisolated(unsafe)" Bar"#\n'
            '  let s4 = ##"Bar #"nonisolated(unsafe)"# Bar"##\n'
            '  let s5 = #"""\n'
            "    nonisolated(unsafe) Bar\n"
            '    """#\n'
            '  let s6 = ##"""\n'
            '    nonisolated(unsafe) Bar """#\n'
            '    """##\n'
            '  let s7 = "ok \\(Foo.self) \\"Bar nonisolated(unsafe)\\""\n'
            '  let s8 = #"""#\n'
            '  let s9 = #""""#\n'
            '  let s10 = ##"""##\n'
            "  let r1 = #/Bar nonisolated(unsafe)/#\n"
            "  let r2 = ##/\n"
            "    Bar /# nonisolated(unsafe)\n"
            "  /##\n"
            "  nonisolated(unsafe) static var liveFlag = 0\n"
            "  let baz: Baz\n"
            "}\n",
            encoding="utf-8",
        )
        (src / "Bar.swift").write_text(
            "struct Bar { let f: Foo }\n", encoding="utf-8"
        )
        (src / "Baz.swift").write_text(
            "struct Baz { let f: Foo }\n", encoding="utf-8"
        )
        res = analyze_repo(root)
        assert_eq("(d) nonisolated_unsafe", res["metrics"]["nonisolated_unsafe"], 1)
        assert_eq(
            "(d) largest_file_scc",
            res["largest_file_scc"],
            {"size": 2, "members": ["Baz.swift", "Foo.swift"]},
        )
        assert_eq(
            "(d) largest_type_scc",
            res["largest_type_scc"],
            {"size": 2, "members": ["Baz", "Foo"]},
        )

    # (e) Empty Sources/ directory (and missing Sources/) fails closed (non-zero exit)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "Sources").mkdir()
        buf = io.StringIO()
        with contextlib.redirect_stderr(buf):
            rc = main(["--root", str(root), "--check"])
        assert_eq("(e) empty Sources/ exit non-zero", rc != 0, True)

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        buf = io.StringIO()
        with contextlib.redirect_stderr(buf):
            rc = main(["--root", str(root), "--check"])
        assert_eq("(e) missing Sources/ exit non-zero", rc != 0, True)

    # (f) Top-level struct and extension immediately following literal-valued lines
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "Alpha.swift").write_text(
            "let limit = 10\n"
            "struct Alpha {\n"
            "  let beta: Beta\n"
            "}\n",
            encoding="utf-8",
        )
        (src / "Beta.swift").write_text(
            "struct Beta {}\n"
            'let label = "x"\n'
            "extension Beta {\n"
            "  var alpha: Alpha { fatalError() }\n"
            "}\n",
            encoding="utf-8",
        )
        res = analyze_repo(root)
        assert_eq("(f) top_level_type_count", res["top_level_type_count"], 2)
        assert_eq(
            "(f) largest_file_scc",
            res["largest_file_scc"],
            {"size": 2, "members": ["Alpha.swift", "Beta.swift"]},
        )
        assert_eq(
            "(f) largest_type_scc",
            res["largest_type_scc"],
            {"size": 2, "members": ["Alpha", "Beta"]},
        )

    # (g) Multiline typealias preserves outgoing edges without swallowing following struct
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        src.mkdir()
        (src / "Aliases.swift").write_text(
            "typealias A =\n"
            "\n"
            "    Foo\n"
            "struct AfterA {\n"
            "  let a: A\n"
            "}\n"
            "typealias B = Foo &\n"
            "    Bar\n"
            "typealias C = Foo\n"
            "    & Bar\n",
            encoding="utf-8",
        )
        (src / "Foo.swift").write_text(
            "struct Foo {\n"
            "  let after: AfterA\n"
            "}\n",
            encoding="utf-8",
        )
        (src / "Bar.swift").write_text(
            "struct Bar {\n"
            "  let b: B\n"
            "  let c: C\n"
            "}\n",
            encoding="utf-8",
        )
        decl, scopes = extract_top_level_types_and_scopes(
            (src / "Aliases.swift").read_text(encoding="utf-8")
        )
        assert_eq("(g) declared types", decl, ["A", "AfterA", "B", "C"])
        assert_eq("(g) A refs", scopes["A"], {"Foo"})
        assert_eq("(g) B refs", scopes["B"], {"Bar", "Foo"})
        assert_eq("(g) C refs", scopes["C"], {"Bar", "Foo"})
        res = analyze_repo(root)
        assert_eq("(g) top_level_type_count", res["top_level_type_count"], 6)
        assert_eq(
            "(g) largest_type_scc",
            res["largest_type_scc"],
            {"size": 3, "members": ["A", "AfterA", "Foo"]},
        )

    # (h) Recursive Sources/ scan discovers nested Swift files keyed by POSIX relative path
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "Sources"
        sub = src / "Sub"
        sub.mkdir(parents=True)
        (src / "Root.swift").write_text(
            "struct Root { let n: Nested }\n", encoding="utf-8"
        )
        (sub / "Nested.swift").write_text(
            "struct Nested {\n"
            "  let r: Root\n"
            "  nonisolated(unsafe) static var flag = 1\n"
            "}\n",
            encoding="utf-8",
        )
        res = analyze_repo(root)
        assert_eq("(h) swift_file_count", res["swift_file_count"], 2)
        assert_eq(
            "(h) largest_file_scc",
            res["largest_file_scc"],
            {"size": 2, "members": ["Root.swift", "Sub/Nested.swift"]},
        )
        assert_eq(
            "(h) largest_type_scc",
            res["largest_type_scc"],
            {"size": 2, "members": ["Nested", "Root"]},
        )
        assert_eq(
            "(h) nonisolated_unsafe_by_file",
            res["nonisolated_unsafe_by_file"],
            {"Sub/Nested.swift": 1},
        )

    # (i) Fail-closed EOF/unterminated comments, strings, interpolations, and extended regexes
    unterminated_cases = [
        ("block comment", "struct Bad { /* unterminated\n"),
        ("single-line string", 'struct Bad { let s = "unterminated\n}\n'),
        ("multiline string", 'struct Bad { let s = """\nunterminated\n'),
        ("interpolation", 'struct Bad { let s = "\\(Foo'),
        ("extended regex", "struct Bad { let r = #/unterminated\n"),
    ]
    for label, content in unterminated_cases:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "Sources"
            src.mkdir()
            (src / "Bad.swift").write_text(content, encoding="utf-8")
            buf = io.StringIO()
            with contextlib.redirect_stderr(buf):
                rc = main(["--root", str(root), "--check"])
            assert_eq(f"(i) unterminated {label} exit non-zero", rc != 0, True)
            assert_eq(
                f"(i) unterminated {label} names file",
                "Bad.swift" in buf.getvalue(),
                True,
            )

    if failures:
        for msg in failures:
            print(f"SELF-TEST FAIL: {msg}", file=sys.stderr)
        return 1

    print("SELF-TEST PASS: all 9 cases (a)-(i) verified")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Track and ratchet Swift 6 DAG SCC sizes and nonisolated(unsafe) counts."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root containing Sources/ (default: parent of scripts/)",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Check metrics against ratchet ceilings and exit 1 on violation (default mode)",
    )
    parser.add_argument(
        "--report",
        action="store_true",
        help=(
            "Print summary table, largest SCCs, top-10 greedy cuts, and per-file "
            "nonisolated(unsafe) counts (exits 0 on a ceiling breach unless --check is also given)"
        ),
    )
    parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help=(
            "Print machine-readable JSON output "
            "(exits 0 on a ceiling breach unless --check is also given)"
        ),
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Run built-in isolated self-tests and exit",
    )

    args = parser.parse_args(argv)

    if args.self_test:
        return run_self_test()

    check_mode = args.check or (not args.report and not args.as_json)

    try:
        result = analyze_repo(args.root)
    except (FileNotFoundError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    ceilings = {
        "file_max_scc": CEILING_FILE_SCC,
        "type_max_scc": CEILING_TYPE_SCC,
        "nonisolated_unsafe": CEILING_NONISOLATED_UNSAFE,
    }
    passed, rows = evaluate_ceilings(result["metrics"], ceilings)

    if args.as_json:
        payload = {
            "passed": passed,
            "swift_file_count": result["swift_file_count"],
            "top_level_type_count": result["top_level_type_count"],
            "metrics": result["metrics"],
            "ceilings": ceilings,
            "headroom": {r["metric"]: r["headroom"] for r in rows},
            "largest_file_scc": result["largest_file_scc"],
            "largest_type_scc": result["largest_type_scc"],
            "greedy_cuts": result["greedy_cuts"],
            "nonisolated_unsafe_by_file": result["nonisolated_unsafe_by_file"],
        }
        print(json.dumps(payload, indent=2))
        return 0 if (not check_mode or passed) else 1

    if args.report:
        print_report(result, rows)
        return 0 if (not check_mode or passed) else 1

    # Default --check output
    print_summary_table(rows)
    if passed:
        improved = [r for r in rows if r["headroom"] > 0]
        if improved:
            parts = ", ".join(
                f"{r['metric']} has {r['headroom']} headroom toward 0" for r in improved
            )
            print(f"PASS: all metrics within ceilings ({parts})")
        else:
            print("PASS: all metrics at or below ceilings")
        return 0

    for r in rows:
        if not r["ok"]:
            over = r["current"] - r["ceiling"]
            print(
                f"FAIL: {r['metric']} is {r['current']} "
                f"(exceeds ceiling {r['ceiling']} by +{over})",
                file=sys.stderr,
            )
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
