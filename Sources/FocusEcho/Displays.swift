import CoreGraphics
import Foundation

struct CaptureScreen {
    let id: CGDirectDisplayID
    let frame: CGRect
    let builtIn: Bool

    static func current(_ ids: [CGDirectDisplayID]) -> [Self] {
        ids.sorted().compactMap { id in
            guard CGDisplayIsActive(id) != 0, CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay else { return nil }
            return Self(id: id, frame: CGDisplayBounds(id), builtIn: CGDisplayIsBuiltin(id) != 0)
        }
    }
}

// Both CGWindowList and CGDisplayBounds use global points with a top-left origin.
// Keep unavailable windows in z-order: an exclusion must never uncover a window below it.
struct WindowLayer {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect

    static func ordered() -> [Self] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return rows.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  !frame.isEmpty else { return nil }
            return Self(id: id, pid: pid, frame: frame)
        }
    }
}

struct CaptureTarget {
    let id: CGWindowID
    let screen: CaptureScreen
    let display: String
    let ambient: Bool

    static func select(screens: [CaptureScreen], stack: [WindowLayer], front: pid_t, multi: Bool) -> [Self] {
        guard let first = stack.first(where: { $0.pid == front && $0.frame.width >= 100 && $0.frame.height >= 70 })
        else { return [] }
        func area(_ screen: CaptureScreen) -> CGFloat {
            let part = first.frame.intersection(screen.frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let primary = screens.max(by: { area($0) < area($1) }), area(primary) > 0 else { return [] }
        let external = screens.filter { !$0.builtIn }.map(\.id)
        func target(_ window: WindowLayer, _ screen: CaptureScreen, _ ambient: Bool) -> Self {
            let name = external.firstIndex(of: screen.id).map { "外接屏 \($0 + 1)" } ?? "内建屏"
            return Self(id: window.id, screen: screen, display: name, ambient: ambient)
        }
        var targets = [target(first, primary, false)]
        guard multi else { return targets }
        for screen in screens where screen.id != primary.id {
            guard let top = stack.first(where: { $0.frame.intersects(screen.frame) }),
                  !targets.contains(where: { $0.id == top.id || $0.screen.frame == screen.frame }) else { continue }
            let visible = top.frame.intersection(screen.frame)
            guard visible.width >= 100, visible.height >= 70 else { continue }
            targets.append(target(top, screen, true))
        }
        return targets
    }
}
