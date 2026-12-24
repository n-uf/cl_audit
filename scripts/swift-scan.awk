# Reads Swift source for the UI guard (scripts/ui-guard.sh). Comments (line and block, nested) are cut and string literals
# emptied first (a `//` inside a string is not a comment, a declaration inside a string or comment is no declaration;
# interpolations are code again), one output line per input line.
#   awk -v mode=clean -f swift-scan.awk File.swift...          the cleaned code, line for line
#   awk -v mode=scan [-v root=DIR/] [-v views="Name Name ..."] -f swift-scan.awk DIR/Sources/*.swift
#         prints `type Sources/File.swift Name` for each view type and `file Sources/File.swift` for each file that imports
#         SwiftUI (paths without `root`). A view type is a struct, class, enum, extension, actor or protocol with a view parent: a
#         SwiftUI View, ViewModifier, Shape, *Style or Layout, an NSViewRepresentable, an AppKit view, panel, window, menu, button,
#         control, slider ..., a CALayer; or a parent that is itself a view type (one of `views`, or found in this run, to a fixed
#         point: `final class X: SomeBaseView`, a local `protocol P: View` and its conformers, a typealias of any of them; the
#         alias itself is none). A declaration's header may run over lines up to its `{`. The same name twice in one file (nested
#         types) is Name, Name#2, Name#3.

function clean(s,   out, i, n, c, c2, c3) {
  out = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1); c2 = substr(s, i, 2); c3 = substr(s, i, 3)
    if (blk > 0) {
      if (c2 == "*/") { blk--; i++ } else if (c2 == "/*") { blk++; i++ }
      continue
    }
    if (instr) {
      if (c == "\\") {
        if (c2 == "\\(") { nst++; saved[nst] = instr; pd[nst] = 0; instr = 0 }
        i++
        continue
      }
      if (instr == 1 && c == "\"") { instr = 0; out = out "\""; continue }
      if (instr == 2 && c3 == "\"\"\"") { instr = 0; out = out "\"\"\""; i += 2; continue }
      continue
    }
    if (c2 == "//") break
    if (c2 == "/*") { blk++; i++; continue }
    if (c3 == "\"\"\"") { instr = 2; out = out "\"\"\""; i += 2; continue }
    if (c == "\"") { instr = 1; out = out "\""; continue }
    if (nst > 0) {
      if (c == "(") pd[nst]++
      else if (c == ")") { if (pd[nst] == 0) { instr = saved[nst]; nst--; continue } pd[nst]-- }
    }
    out = out c
  }
  if (instr == 1) { instr = 0; nst = 0 }
  return out
}

# the part of a declaration line after its attributes and modifiers
function strip_mods(line) {
  sub(/^[[:space:]]+/, "", line)
  while (1) {
    if (match(line, /^@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[[:space:]]+/)) { line = substr(line, RLENGTH + 1); continue }
    if (match(line, /^(public|private|fileprivate|internal|package|open|final|indirect|nonisolated|distributed)[[:space:]]+/)) { line = substr(line, RLENGTH + 1); continue }
    break
  }
  return line
}

# a parent that makes a type a view type by itself
function seed(p) {
  if (p ~ /^(View|ViewModifier|Shape|InsettableShape|Layout|GeometryEffect|Transition|Scene|Commands|ToolbarContent|PreviewProvider|NSViewRepresentable|NSViewControllerRepresentable|NSHostingView|NSHostingController|NSSlider|NSStepper|NSSwitch|NSPopover|NSMenu)$/) return 1
  if (p ~ /^(NSBox|NSText|NSScroller|NSComboBox|NSDatePicker|NSColorWell|NSProgressIndicator|NSLevelIndicator|NSSearchField|NSTokenField|NSCollectionViewItem)$/) return 1
  # SwiftUI's own style protocols, by name (a generic *Style also catches Foundation's FormatStyle, ShapeStyle and the like)
  if (p ~ /^(ButtonStyle|PrimitiveButtonStyle|ToggleStyle|LabelStyle|MenuStyle|PickerStyle|TextFieldStyle|ListStyle|GroupBoxStyle|ProgressViewStyle|GaugeStyle|FormStyle|LabeledContentStyle|DatePickerStyle|ControlGroupStyle|DisclosureGroupStyle|TableStyle)$/) return 1
  if (p ~ /^NS[A-Za-z]*(View|Panel|Window|Button|Control|TextField|Cell|ViewController|WindowController)$/) return 1
  if (p ~ /^CA[A-Za-z]*Layer$/) return 1
  return 0
}

# one declaration that starts `text` (line i of the file, or what follows a `{` or `;` on it); its header may run on
function decl(text, i,   j, name, rest, np, k, parts, p, hit, alias) {
  text = strip_mods(text)
  alias = 0
  # (`typealias Base = NSView`: read as a parent's other name)
  if (text ~ /^typealias[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[^=]*=/) { alias = 1; sub(/^typealias/, "class", text); sub(/=/, ":", text); sub(/[;}].*$/, "", text); text = text "{" }
  if (!match(text, /^(struct|class|enum|extension|actor|protocol)[[:space:]]+/)) return
  for (j = i; text !~ /\{/ && j < i + 10 && j < n; j++) text = text " " strip_mods(cl[j + 1])
  sub(/^(struct|class|enum|extension|actor|protocol)[[:space:]]+/, "", text)
  if (!match(text, /^[A-Za-z_][A-Za-z0-9_.]*/)) return
  name = substr(text, 1, RLENGTH); rest = substr(text, RLENGTH + 1)
  if (name ~ /^(func|var|let|init|subscript|deinit|typealias|associatedtype)$/) return
  while (sub(/<[^<>]*>/, "", rest)) {}
  sub(/[[:space:]]+where[[:space:]].*$/, "", rest); sub(/\{.*$/, "", rest)
  if (rest !~ /^[[:space:]]*:/) return
  sub(/^[[:space:]]*:/, "", rest)
  gsub(/&/, ",", rest)                                   # `View & Equatable`: each is a parent
  np = split(rest, parts, ",")
  hit = 0; dn++
  dpar[dn] = ""
  for (k = 1; k <= np; k++) {
    p = parts[k]
    while (sub(/^[[:space:]]*@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[[:space:]]*/, "", p)) {}   # `@MainActor View`: the attribute is not the parent
    gsub(/[[:space:]]/, "", p); sub(/^.*\./, "", p)                 # (the module or the outer type named in front)
    if (p == "") continue
    dpar[dn] = dpar[dn] "," p
    if (seed(p)) hit = 1
  }
  dfile[dn] = rel; dname[dn] = name; dview[dn] = hit; dalias[dn] = alias
}

function finish_file(   i, line, rest) {
  for (i = 1; i <= n; i++) {
    line = cl[i]
    if (line ~ /(^|[;{])[[:space:]]*(@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?SwiftUI(Core)?([^A-Za-z0-9_]|$)/) files[rel] = 1
    decl(line, i)
    rest = line
    while (match(rest, /[{};]/)) { rest = substr(rest, RSTART + 1); decl(rest, i) }
  }
}

BEGIN {
  if (mode == "scan") { m = split(views, names, " "); for (i = 1; i <= m; i++) known[names[i]] = 1 }
}
FNR == 1 {
  if (mode == "scan" && NR > 1) finish_file()
  blk = 0; instr = 0; nst = 0; n = 0
  rel = FILENAME; if (root != "" && index(rel, root) == 1) rel = substr(rel, length(root) + 1)
}
mode == "clean" { print clean($0); next }
{ cl[++n] = clean($0) }
END {
  if (mode != "scan") exit
  finish_file()
  for (d = 1; d <= dn; d++) if (dview[d]) known[dname[d]] = 1
  do {
    changed = 0
    for (d = 1; d <= dn; d++) {
      if (dview[d]) continue
      np = split(dpar[d], ps, ",")
      for (k = 2; k <= np; k++) if (ps[k] in known) { dview[d] = 1; known[dname[d]] = 1; changed = 1; break }
    }
  } while (changed)
  for (d = 1; d <= dn; d++) {
    if (!dview[d] || dalias[d]) continue
    c = ++seen[dfile[d] SUBSEP dname[d]]
    print "type " dfile[d] " " dname[d] (c > 1 ? "#" c : "")
  }
  for (r in files) print "file " r
}
