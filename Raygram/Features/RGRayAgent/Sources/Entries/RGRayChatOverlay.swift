import UIKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import Postbox
import RGCore
import RGHooks
import RGFeaturesShared
import RayContracts
import ComponentFlow
import GlassBackgroundComponent

enum RGRayChatOverlayRegistration {
    static func register() {
        RGChatScreenHooks.titlePull.register({ context, title, host, resolve in
            MainActor.assumeIsolated {
                let pull = RGRayTitlePull(context: context, host: host, resolve: resolve)
                title.addGestureRecognizer(pull)
                if RGRaySettings.isEnabled.value(for: context.account.id.rg) {
                    var actions = title.accessibilityCustomActions ?? []
                    actions.append(UIAccessibilityCustomAction(name: RGAppStrings.Ray.Entry.chatButtonA11y) { [weak pull] _ in
                        pull?.open() ?? false
                    })
                    title.accessibilityCustomActions = actions
                }
            }
        }, order: 100)
    }
}

/// A directional pan on the title only. Never installs a recognizer on history or on the composer.
private final class RGRayTitlePull: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    private weak var context: AccountContext?
    private weak var host: RGChatHeaderHost?
    private let resolve: () -> (ChatLocation, CGRect?)?
    private var drop: RGRayLiquidDrop?
    private var origin: CGRect = .zero
    private var startLocation: ChatLocation?
    private var armed = false
    private let feedback = UIImpactFeedbackGenerator(style: .soft)

    init(context: AccountContext, host: RGChatHeaderHost, resolve: @escaping () -> (ChatLocation, CGRect?)?) {
        self.context = context
        self.host = host
        self.resolve = resolve
        super.init(target: nil, action: nil)
        self.maximumNumberOfTouches = 1
        self.delegate = self
        self.addTarget(self, action: #selector(self.changed))
    }

    private func source() -> (AccountContext, ChatLocation, CGRect)? {
        guard let context, let title = self.view, title.window != nil,
              let (location, frame) = self.resolve(), let peer = location.peerId,
              peer.namespace != Namespaces.Peer.SecretChat else { return nil }
        let account = context.account.id.rg
        guard RGRaySettings.isEnabled.value(for: account),
              !RGRaySettings.excludedPeers.value(for: account).contains(peer.rgKey),
              !RGChatProtection.isProtected(account: account, peerId: peer) else { return nil }
        let width = min(180, title.bounds.width)
        let fallback = CGRect(x: title.bounds.midX - width / 2, y: title.bounds.midY - 18, width: width, height: 36)
        return (context, location, frame ?? fallback)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let (_, _, pill) = self.source() else { return false }
        let velocity = self.velocity(in: self.view)
        let start = self.location(in: self.view)
        let translation = self.translation(in: self.view)
        return velocity.y > abs(velocity.x) * 1.35 &&
            pill.insetBy(dx: -6, dy: -9).contains(CGPoint(x: start.x - translation.x, y: start.y - translation.y))
    }

    @objc private func changed() {
        guard let title = self.view, let window = title.window else { self.finish(false); return }
        let distance = max(0, self.translation(in: window).y)
        switch self.state {
        case .began, .changed:
            if self.state == .began {
                guard let (context, location, pill) = self.source() else { return }
                self.startLocation = location
                self.origin = title.convert(pill, to: window)
                let preview = RGRayLiquidDrop(frame: window.bounds)
                preview.dark = RGRayUISupport.theme(context).overallDarkAppearance
                window.addSubview(preview)
                self.drop = preview
                self.feedback.prepare()
            }
            let ready = distance >= 64
            if ready && !self.armed { self.feedback.impactOccurred() }
            self.armed = ready
            self.drop?.drawPull(from: self.origin, distance: distance, panelsBottom: self.host?.rgPanelsBottom(in: window))
        case .ended:
            self.finish(distance >= 64 || (distance > 28 && self.velocity(in: window).y > 650))
        case .failed, .cancelled:
            self.finish(false)
        default:
            break
        }
    }

    override func reset() {
        super.reset()
        self.finish(false)
    }

    private func finish(_ commit: Bool) {
        guard let preview = self.drop else { return }
        self.drop = nil
        let opened = commit && self.open(startFrame: preview.capsuleFrame)
        self.startLocation = nil
        self.armed = false
        preview.retire(opened: opened)
    }

    func open(startFrame: CGRect? = nil) -> Bool {
        guard let (context, location, pill) = self.source(), let title = self.view, let window = title.window,
              let peer = location.peerId else { return false }
        if let original = self.startLocation, original.peerId != peer || original.threadId != location.threadId { return false }
        let account = context.account.id.rg
        let scope = RGRayChatScope(accountID: RayAccountID(account.stringValue), peerID: peer.toInt64(),
                                   threadID: location.threadId, selectedMessages: [])
        let anchor = title.convert(pill, to: window).maxY - window.safeAreaInsets.top
        RGRayPanelController.present(context: context, scope: .chat(scope), from: self.host, titleBottom: anchor,
                                     quickStartFrame: startFrame)
        return true
    }
}

/// The preview is decorative. Only a committed gesture may create a conversation or request focus.
private final class RGRayLiquidDrop: UIView {
    private let glass = GlassBackgroundView()
    private let neck = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let maskShape = CAShapeLayer()
    private let symbol = UIImageView(image: UIImage(systemName: "sparkles"))
    var dark = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.accessibilityElementsHidden = true
        self.neck.layer.mask = self.maskShape
        self.addSubview(self.neck)
        self.addSubview(self.glass)
        self.symbol.contentMode = .scaleAspectFit
        self.addSubview(self.symbol)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var capsuleFrame: CGRect { self.glass.convert(self.glass.bounds, to: self.window) }

    func drawPull(from pill: CGRect, distance: CGFloat, panelsBottom: CGFloat?) {
        let p = min(1, distance / 64)
        let reduced = UIAccessibility.isReduceMotionEnabled
        let solid = UIAccessibility.isReduceTransparencyEnabled
        let progress: CGFloat = reduced ? 1 : p * p * (3 - 2 * p)
        let safe = self.bounds.inset(by: self.safeAreaInsets)
        let width = 38 + (min(RGRayQuickLayout.maxWidth, safe.width - 2 * RGRayQuickLayout.sideInset) - 38) * progress
        let height = 36 + 20 * progress
        let x = pill.midX + (safe.midX - pill.midX) * progress
        let target = RGRayQuickLayout.top(titleBottom: pill.maxY, panelsBottom: panelsBottom)
        let start = panelsBottom.map { max($0 + 2, pill.maxY) } ?? (pill.maxY - 22)
        let overshoot = reduced ? 0 : 6 * (1 - exp(-max(0, distance - 64) / 40))
        let y = start + (target - start) * progress + overshoot
        let frame = CGRect(x: x - width / 2, y: y, width: width, height: height)
        self.alpha = min(1, p * 3)
        self.glass.frame = frame
        self.glass.backgroundColor = UIColor(white: self.dark ? 0.1 : 1, alpha: solid ? 1 : 0.5)
        self.glass.layer.cornerRadius = height / 2
        self.glass.update(size: frame.size, cornerRadius: height / 2, isDark: self.dark,
                          tintColor: .init(kind: .panel), isInteractive: false, isVisible: !solid, transition: .immediate)
        self.symbol.tintColor = self.dark ? .white : .black
        self.symbol.frame = CGRect(x: x - 11, y: frame.midY - 11, width: 22, height: 22)
        self.neck.isHidden = reduced || solid || p >= 1 || panelsBottom != nil
        guard !self.neck.isHidden else { return }
        // Two concave edges, tangent to the source and the emerging capsule.
        let top = pill.maxY - 3
        let bottom = max(top + 2, y + 6)
        let mid = (bottom - top) / 2
        let radius = min(pill.width * 0.32, 30) * (1 - p * p)
        self.neck.frame = CGRect(x: pill.midX - 40, y: top, width: 80, height: bottom - top)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 40 - radius, y: 0))
        path.addCurve(to: CGPoint(x: 40 - radius, y: 2 * mid),
                      controlPoint1: CGPoint(x: 40, y: 0), controlPoint2: CGPoint(x: 40, y: 2 * mid))
        path.addLine(to: CGPoint(x: 40 + radius, y: 2 * mid))
        path.addCurve(to: CGPoint(x: 40 + radius, y: 0),
                      controlPoint1: CGPoint(x: 40, y: 2 * mid), controlPoint2: CGPoint(x: 40, y: 0))
        path.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.maskShape.frame = self.neck.bounds
        self.maskShape.path = path.cgPath
        CATransaction.commit()
    }

    func retire(opened: Bool) {
        UIView.animate(withDuration: opened ? 0.16 : 0.22, delay: opened ? 0.04 : 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = 0
            if !opened && !UIAccessibility.isReduceMotionEnabled {
                self.glass.transform = CGAffineTransform(scaleX: 0.78, y: 0.85)
                self.symbol.transform = CGAffineTransform(scaleX: 0.78, y: 0.85)
            }
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
