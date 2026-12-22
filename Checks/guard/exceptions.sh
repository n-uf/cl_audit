# Every way a check suite's program gets more than the guard (guard.sb.in), in this one file, each with its reason.
# Sourced by make-guard.sh and Checks/run.sh. Nothing else may loosen the guard.
#
# (signin has no exception: the one Keychain read it made with the real /usr/bin/security is answered by a stand-in in
#  the suite itself.)

# the parts that have a profile of their own: the guard's rules, then these (the last matching rule wins)
guard_exception_parts="backup reader-notice"

guard_exception_rules() {   # guard_exception_rules PART WORK (the checkout's Checks/.work)
  case "$1" in
    backup)
      cat <<EOF
; "a setuid file is refused": the suite sets that bit on a file of its own, under its own folder, to see the app refuse it
(allow file-write-setugid (subpath "$2/backup"))
; "the sampler saw hdiutil": the suite lists command lines with /bin/ps, which is setuid, and a sandboxed program can't
; start one of those; ps alone runs outside the sandbox
(allow process-exec (literal "/bin/ps") (with no-sandbox))
EOF
      ;;
    reader-notice)
      # not the reader suite: one check of it, in a process of its own that does nothing else (run.sh, --notice-only)
      cat <<'EOF'
; "the change note reloads it": posts and hears a notice between programs, under a made-up name. A sandbox can't allow
; notices by name, only all or none, so the check has a process to itself
(allow mach-lookup (global-name-regex #"^com\.apple\.distributed_notifications"))
EOF
      ;;
  esac
}

# the parts whose programs run outside the guard altogether: says why, and fails for every other part
guard_outside_reason() {   # guard_outside_reason PART
  case "$1" in
    kit) echo "the vendored cl_kit's own runner (never edited here) starts its suites itself, and compiles as it goes" ;;
    docktile) echo "its children start in sandboxes of their own, and sandboxes don't nest" ;;
    *) return 1 ;;
  esac
}
