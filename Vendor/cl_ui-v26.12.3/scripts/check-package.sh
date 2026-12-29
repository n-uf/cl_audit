#!/usr/bin/env bash
# The package as SwiftPM builds it, and what each library may be linked into:
#   1. swift build and swift test
#   2. every library (CLUITokens, CLUI and cl_ui over them) built with -application-extension (no target has the flag itself: a
#      package with unsafe flags can't be a dependency by version)
#   3. CLUITokens has no SwiftUI: not in its sources, not in its symbols, not in a plug-in linked with it alone
# Leaves everything under .build and .work/package.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/modules.sh

ui_lint && echo "ok: the lint passes"
swift build 2>&1 | tail -3; echo "ok: swift build"
swift build --build-path .build/extension --target cl_ui -Xswiftc -application-extension 2>&1 | tail -3
echo "ok: CLUITokens, CLUI and cl_ui build with -application-extension"

work=.work/package; rm -rf "$work"; mkdir -p "$work"
ui_tokens_build "$work" -O
# (symbols of SwiftUI's own modules: SwiftUI, SwiftUICore. All of them are read before any is printed: a `head` in the test's own
# pipeline ends it early, and under pipefail that reads as "none found")
hits="$(nm "$work/libCLUITokens.a" 2>/dev/null | grep -E '7SwiftUI|11SwiftUICore|SwiftUI\.framework' || true)"
if [ -n "$hits" ]; then
  echo "CLUITokens has SwiftUI symbols:" >&2
  printf '%s\n' "$hits" | head -n 10 >&2 || true
  exit 1
fi
[ "$(nm "$work/libCLUITokens.a" 2>/dev/null | grep -c 'CLUITokens')" -gt 100 ] || { echo "nm read nothing of CLUITokens" >&2; exit 1; }
echo "ok: no SwiftUI symbol in CLUITokens"

# a plug-in as the Dock loads one: a bundle, extension-safe, over CLUITokens alone
cat > "$work/plugin.swift" <<'SWIFT'
import AppKit
import CLUITokens
@objc(TokenPlugin) public final class TokenPlugin: NSObject {
    @objc public func draw(_ r: NSRect) {
        let t = FaceTheme.of(.std, highContrast: true)
        t.ink.text.nsColor.setFill(); r.fill()
        LevelPalette.nsColor(.crimson, role: .tile).setFill(); r.fill()
        HatchSpec.stale(light: false).fill(NSBezierPath(rect: r))
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        IdentityBadgePainter.draw(IdentityBadgeSpec(name: "Work", style: .emblem, tint: .hex(0x6366f1), symbol: "terminal"), theme: t, in: ctx, rect: r)
        MeterPainter.draw(UsageMeterValue(name: "Week", percent: 62, tone: .amber, stale: true, elapsed: 40), theme: t, in: ctx, rect: r)
    }
}
SWIFT
link=(); while IFS= read -r f; do link+=("$f"); done < <(ui_tokens_link "$work")
swiftc -swift-version 6 -parse-as-library -target "$ui_target" -application-extension -emit-library -Xlinker -bundle -o "$work/plugin" "$work/plugin.swift" "${link[@]}" \
  || { echo "a plug-in over CLUITokens alone doesn't link" >&2; exit 1; }
if otool -L "$work/plugin" | grep SwiftUI; then echo "a plug-in over CLUITokens loads SwiftUI" >&2; exit 1; fi
echo "ok: a plug-in links CLUITokens alone and loads no SwiftUI"

# (the tests last: they take the longest)
if swift test > "$work/test.log" 2>&1; then
  grep 'Executed' "$work/test.log" | tail -1 | sed 's/^[[:space:]]*/ok: swift test: /'
else
  grep -E 'error:|failed|Executed' "$work/test.log" | cut -c1-400 | tail -40 >&2; echo "swift test failed ($work/test.log)" >&2; exit 1
fi
