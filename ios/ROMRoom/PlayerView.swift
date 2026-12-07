import SwiftUI
import WebKit

struct PlayerView: View {
    let launch: PlayerLaunch
    let onStarted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = PlayerModel()
    @State private var leaving = false
    @State private var saveFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: leave) {
                    Label("Library", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .disabled(leaving)

                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(launch.game.title).font(.subheadline.weight(.semibold))
                    Text(launch.system.shortName).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 16)
            .background(RoomTheme.panel)

            ZStack {
                if launch.system.id == "nds" {
                    GeometryReader { geometry in
                        let landscape = geometry.size.width > geometry.size.height
                        let showControls = model.hasStarted
                        DSPlayerWebView(webView: model.webView, rotationChanged: model.setDSRotation)
                            .padding(.horizontal, showControls && landscape ? 112 : 0)
                            .padding(.bottom, showControls && !landscape ? 206 : 0)
                        if showControls {
                            DSControls(landscape: landscape, send: model.sendDSButton)
                        }
                    }
                } else {
                    PlayerWebView(webView: model.webView)
                }
                if let error = model.error {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title)
                            .foregroundStyle(RoomTheme.accent)
                            .accessibilityHidden(true)
                        Text(error)
                            .multilineTextAlignment(.center)
                        Button("Try Again") { Task { await model.load(launch, restartingListener: true) } }
                            .buttonStyle(.bordered)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoomTheme.background)
                    .accessibilityElement(children: .contain)
                } else if !model.isReady {
                    ProgressView("Loading player…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoomTheme.background)
                }
            }
        }
        .background(RoomTheme.background.ignoresSafeArea())
        .persistentSystemOverlays(.hidden)
        .interactiveDismissDisabled()
        .task {
            model.onStarted = onStarted
            await model.load(launch)
            UIApplication.shared.isIdleTimerDisabled = !Task.isCancelled
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.close(launch.id)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.setBackground(true) }
            if phase == .active { model.setBackground(false) }
        }
        .alert("Couldn’t finish saving", isPresented: $saveFailed) {
            Button("Keep Playing", role: .cancel) {}
            Button("Return to Library", role: .destructive) { dismiss() }
        } message: {
            Text("The latest in-game save may still be pending.")
        }
    }

    private func leave() {
        leaving = true
        Task {
            if await model.flush() {
                dismiss()
            } else {
                leaving = false
                saveFailed = true
            }
        }
    }
}

private struct DSControls: View {
    let landscape: Bool
    let send: (Int, Bool) -> Void

    var body: some View {
        HStack {
            VStack(spacing: 4) {
                button("L", 10, width: 82)
                button("↑", 4, label: "Up")
                HStack(spacing: 2) {
                    button("←", 6, label: "Left")
                    Spacer().frame(width: 32)
                    button("→", 7, label: "Right")
                }
                button("↓", 5, label: "Down")
                button("Select", 2, width: 82)
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                button("R", 11, width: 82)
                button("X", 9)
                HStack(spacing: 2) {
                    button("Y", 1)
                    Spacer().frame(width: 32)
                    button("A", 8)
                }
                button("B", 0)
                button("Start", 3, width: 82)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, landscape ? 0 : 8)
        .frame(maxHeight: .infinity, alignment: landscape ? .center : .bottom)
    }

    private func button(_ title: String, _ input: Int, label: String? = nil, width: CGFloat = 32) -> some View {
        DSButton(title: title, label: label ?? title) { pressed in send(input, pressed) }
            .frame(width: width, height: 36)
    }
}

private struct DSButton: UIViewRepresentable {
    let title: String
    let label: String
    let send: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(send: send) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        button.configuration = configuration
        button.accessibilityLabel = label
        button.addTarget(context.coordinator, action: #selector(Coordinator.buttonDown), for: .touchDown)
        button.addTarget(context.coordinator, action: #selector(Coordinator.buttonUp),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.send = send
    }

    static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) {
        coordinator.buttonUp()
    }

    @MainActor
    final class Coordinator: NSObject {
        var send: (Bool) -> Void
        private var pressed = false

        init(send: @escaping (Bool) -> Void) { self.send = send }

        @objc func buttonDown() {
            pressed = true
            send(true)
        }

        @objc func buttonUp() {
            guard pressed else { return }
            pressed = false
            send(false)
        }
    }
}

private struct PlayerWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private struct DSPlayerWebView: UIViewControllerRepresentable {
    let webView: WKWebView
    let rotationChanged: (Int) -> Void

    func makeUIViewController(context: Context) -> DSPlayerController {
        DSPlayerController(webView: webView, rotationChanged: rotationChanged)
    }

    func updateUIViewController(_ controller: DSPlayerController, context: Context) {}
}

private final class DSPlayerController: UIViewController {
    private let webView: WKWebView
    private let rotationChanged: (Int) -> Void
    private var lastRotation: Int?

    init(webView: WKWebView, rotationChanged: @escaping (Int) -> Void) {
        self.webView = webView
        self.rotationChanged = rotationChanged
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func loadView() { view = webView }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        reportRotation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in self?.reportRotation() }) { [weak self] _ in
            self?.reportRotation()
        }
    }

    private func reportRotation() {
        guard let screen = view.window?.windowScene?.screen else { return }
        let fixed = screen.fixedCoordinateSpace
        let origin = view.convert(CGPoint.zero, to: fixed)
        let right = view.convert(CGPoint(x: 1, y: 0), to: fixed)
        let interfaceTurns = Int((atan2(right.y - origin.y, right.x - origin.x) / (.pi / 2)).rounded())
        // Undo UIKit's turn so the stacked game image follows the phone's physical turn.
        let rotation = (4 - interfaceTurns) % 4
        guard rotation != lastRotation else { return }
        lastRotation = rotation
        rotationChanged(rotation)
    }
}

@MainActor
private final class PlayerModel: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var isReady = false
    @Published private(set) var error: String?
    var onStarted: (() -> Void)?
    @Published private(set) var hasStarted = false
    private var page: URL?
    private var launchID: UUID?
    private var navigation: WKNavigation?
    private var connectionRetry: PlayerLaunch?
    private var dsRotation: Int?

    lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(PlayerMessages(model: self), name: "player")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        return view
    }()

    func load(_ launch: PlayerLaunch, restartingListener: Bool = false, canRetry: Bool = true) async {
        launchID = launch.id
        connectionRetry = canRetry ? launch : nil
        navigation = nil
        page = nil
        webView.stopLoading()
        webView.navigationDelegate = self
        error = nil
        isReady = false
        hasStarted = false
        do {
            let page = try await PlayerServer.shared.open(launch, restartingListener: restartingListener)
            guard !Task.isCancelled, launchID == launch.id else {
                PlayerServer.shared.close(launch.id)
                return
            }
            self.page = page
            navigation = webView.load(URLRequest(url: page, timeoutInterval: 30))
        } catch {
            guard launchID == launch.id else { return }
            self.error = "Couldn’t open the player. \(error.localizedDescription)"
        }
    }

    func close(_ id: UUID) {
        launchID = nil
        connectionRetry = nil
        navigation = nil
        page = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
        PlayerServer.shared.close(id)
    }

    func flush() async -> Bool {
        guard hasStarted else { return true }
        let result = try? await webView.callAsyncJavaScript(
            "return await window.romRoomFlush();", arguments: [:], in: nil, contentWorld: .page
        )
        return (result as? Bool) == true
    }

    func setBackground(_ inBackground: Bool) {
        guard hasStarted else { return }
        webView.evaluateJavaScript("window.romRoomSetBackground(\(inBackground));", completionHandler: nil)
    }

    func sendDSButton(_ input: Int, pressed: Bool) {
        guard hasStarted else { return }
        webView.evaluateJavaScript("window.romRoomDSButton(\(input), \(pressed));", completionHandler: nil)
    }

    func setDSRotation(_ rotation: Int) {
        dsRotation = rotation
        if isReady {
            webView.evaluateJavaScript("window.romRoomSetDSRotation(\(rotation));", completionHandler: nil)
        }
    }

    func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == page,
              let body = message.body as? [String: String] else { return }
        switch body["type"] {
        case "ready":
            isReady = true
            if let dsRotation { setDSRotation(dsRotation) }
        case "started":
            hasStarted = true
            onStarted?()
        case "error":
            error = body["detail"] ?? "The game could not start."
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.targetFrame?.isMainFrame == true && action.request.url == page ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === self.navigation else { return }
        let error = error as NSError
        if error.domain == NSURLErrorDomain {
            if error.code == NSURLErrorCancelled { return }
            let connectionErrors = [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut]
            if connectionErrors.contains(error.code) {
                if let launch = connectionRetry {
                    connectionRetry = nil
                    Task {
                        guard self.navigation === navigation else { return }
                        await load(launch, restartingListener: true, canRetry: false)
                    }
                } else {
                    self.error = "Couldn’t connect to ROM Room’s local player."
                }
                return
            }
        }
        self.error = "Couldn’t open the player. \(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === self.navigation else { return }
        self.error = "Couldn’t load the player. \(error.localizedDescription)"
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        hasStarted = false
        error = "The player stopped. Try reopening this game."
    }
}

@MainActor
private final class PlayerMessages: NSObject, WKScriptMessageHandler {
    weak var model: PlayerModel?

    init(model: PlayerModel) {
        self.model = model
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        model?.receive(message)
    }
}
