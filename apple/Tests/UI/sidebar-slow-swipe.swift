import SwiftUI
import UIKit
import Logseq

@MainActor
private final class SidebarTestPan: UIPanGestureRecognizer {
    var distance: CGFloat = 0
    var speed: CGFloat = 0
    var phase: UIGestureRecognizer.State = .possible

    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }

    override func translation(in view: UIView?) -> CGPoint { CGPoint(x: distance, y: 0) }
    override func velocity(in view: UIView?) -> CGPoint { CGPoint(x: speed, y: 0) }
}

@main
struct SidebarSlowSwipeCheck {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor static func main() async throws {
        let recentPages = (0..<20).map { ["uuid": "recent-\($0)", "title": "Recent page \($0)"] }
        let result: [String: Any] = [
            "graphName": "Sidebar slow swipe", "selectedGraphId": "sidebar-swipe",
            "isGraphUnlocked": true, "recentPages": recentPages
        ]
        let snapshot = String(decoding: try JSONSerialization.data(withJSONObject: ["ok": true, "result": result]), as: UTF8.self)
        let runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: LGCoreEffectExecutor(callCore: { _ in snapshot }))
        try runtime.applyCoreResponse(snapshot)
        try runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        try runtime.applyHostUpdate(kind: "graph-loading", payload: "false")
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw Failure(description: "Missing window scene")
        }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: LGRendererRoot(renderer: runtime.renderer))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; runtime.stop() }
        try await Task.sleep(for: .milliseconds(500))

        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        let initialViews = views(window)
        guard let target = initialViews.flatMap({ $0.gestureRecognizers ?? [] })
            .first(where: { $0.name == "logseq.sidebar" })?.delegate as? UIView else {
            throw Failure(description: "Missing phone sidebar recognizer")
        }
        let pan = SidebarTestPan()
        func drag(_ phase: UIGestureRecognizer.State, distance: CGFloat, speed: CGFloat = 0) {
            pan.phase = phase
            pan.distance = distance
            pan.speed = speed
            target.perform(NSSelectorFromString("dragged:"), with: pan)
        }
        func flick(_ direction: CGFloat) async throws {
            drag(.began, distance: 0)
            drag(.changed, distance: 90 * direction)
            try await Task.sleep(for: .milliseconds(35))
            drag(.ended, distance: 90 * direction, speed: 1_500 * direction)
            try await Task.sleep(for: .milliseconds(550))
        }

        let initialScrolls = Set(initialViews.compactMap { ($0 as? UIScrollView).map(ObjectIdentifier.init) })
        try await flick(1)
        guard let scroll = views(window).compactMap({ $0 as? UIScrollView }).first(where: {
            !initialScrolls.contains(ObjectIdentifier($0)) && $0.isScrollEnabled && $0.bounds.height > 100
        }) else { throw Failure(description: "Missing sidebar scroller") }
        func position() -> CGFloat { scroll.convert(scroll.bounds, to: window).minX }
        let open = position()
        try await flick(-1)
        let closed = position()
        let travel = open - closed
        let expectedTravel = window.bounds.width * 0.38
        guard abs(travel - expectedTravel) < 2 else {
            throw Failure(description: "Expected the sidebar to travel \(expectedTravel) points, measured \(travel)")
        }

        func slowSwipe(_ fraction: CGFloat, to endpoint: CGFloat, speed: CGFloat = 0,
                       displayedFraction: CGFloat? = nil) async throws {
            let start = position()
            let distance = fraction * travel
            drag(.began, distance: 0)
            for step in 1...8 {
                drag(.changed, distance: distance * CGFloat(step) / 8)
                try await Task.sleep(for: .milliseconds(35))
            }
            if speed == 0 { try await Task.sleep(for: .milliseconds(100)) }
            let beforeRelease = position()
            drag(.ended, distance: distance, speed: speed)
            try await Task.sleep(for: .milliseconds(550))
            let displayedDistance = (displayedFraction ?? fraction) * travel
            guard abs(beforeRelease - start - displayedDistance) < 2 else {
                throw Failure(description: "A \(distance)-point swipe moved the sidebar \(beforeRelease - start) points")
            }
            guard abs(position() - endpoint) < 1 else {
                throw Failure(description: "Sidebar settled at \(position()) after a \(fraction) swipe with speed \(speed). Expected \(endpoint)")
            }
        }
        try await slowSwipe(0.25, to: closed)
        try await slowSwipe(0.37, to: open)
        try await slowSwipe(-0.25, to: open)
        try await slowSwipe(0.50, to: open, displayedFraction: 0.216)
        try await slowSwipe(-0.37, to: closed)
        try await slowSwipe(0.08, to: open, speed: 350)
        print("PASS: Phone sidebar tracks slow swipes, settles from release velocity, and resists beyond its open position")
    }
}
