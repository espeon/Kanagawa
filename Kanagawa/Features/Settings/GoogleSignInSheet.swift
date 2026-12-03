import KanagawaCore
import SwiftUI
#if canImport(WebKit)
import WebKit
#if os(macOS)
import AppKit
#endif

struct GoogleSignInSheet: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.dismiss) private var dismiss

    var onSwitchToCookieImport: (() -> Void)? = nil

    @State private var isCompletingSignIn = false
    @State private var isCookieImportPresented = false
    @State private var errorMessage: String?
    @State private var reloadToken = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isCompletingSignIn {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Completing sign-in…")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(.thinMaterial)
                }

                if let errorMessage {
                    ContentUnavailableView {
                        Label("Sign-In Incomplete", systemImage: "person.crop.circle.badge.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Try Again") {
                            self.errorMessage = nil
                            self.isCompletingSignIn = false
                            self.reloadToken = UUID()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GoogleSignInWebView(
                        reloadToken: reloadToken,
                        isCompleting: $isCompletingSignIn,
                        onLanded: { webView in
                            await harvestAndSignIn(from: webView)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Sign in with Google")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isCompletingSignIn = false
                        dismiss()
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button("Import Cookies", systemImage: "key.horizontal") {
                        isCompletingSignIn = false
                        if let onSwitchToCookieImport {
                            dismiss()
                            onSwitchToCookieImport()
                        } else {
                            isCookieImportPresented = true
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 620)
        #endif
        .interactiveDismissDisabled(isCompletingSignIn)
        .sheet(isPresented: $isCookieImportPresented) {
            CookieImportSheet()
        }
    }

    @MainActor
    private func harvestAndSignIn(from webView: WKWebView) async {
        guard !isCompletingSignIn else { return }
        isCompletingSignIn = true
        defer { isCompletingSignIn = false }

        let session = await WebViewAuthBridge.collectSession(
            from: webView,
            maxAttempts: 25,
            shouldContinue: { isCompletingSignIn }
        )

        guard let session else {
            errorMessage = "Timed out waiting for Google session cookies. Please try signing in again."
            return
        }

        do {
            try await playbackStore.completeSignIn(
                cookies: session.cookies,
                sapisid: session.sapisid
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct GoogleSignInWebView {
    let reloadToken: UUID
    @Binding var isCompleting: Bool
    let onLanded: @MainActor (WKWebView) async -> Void

    private static let loginURL = URL(
        string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F"
    )!

    func makeCoordinator() -> Coordinator {
        Coordinator(onLanded: onLanded)
    }

    private func buildWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = WebViewAuthBridge.desktopSafariUserAgent
        webView.navigationDelegate = coordinator
        coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    private func update(_ webView: WKWebView, coordinator: Coordinator) {
        if coordinator.lastReloadToken != reloadToken {
            coordinator.reset(for: reloadToken)
            webView.load(URLRequest(url: Self.loginURL))
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onLanded: @MainActor (WKWebView) async -> Void
        var lastReloadToken = UUID()
        private var hasTriggeredHarvest = false

        init(onLanded: @escaping @MainActor (WKWebView) async -> Void) {
            self.onLanded = onLanded
        }

        func reset(for token: UUID) {
            lastReloadToken = token
            hasTriggeredHarvest = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !hasTriggeredHarvest,
                  let host = webView.url?.host?.lowercased(),
                  host.contains("music.youtube.com") else {
                return
            }
            hasTriggeredHarvest = true
            Task { @MainActor in
                await onLanded(webView)
            }
        }
    }
}

#if os(iOS)
extension GoogleSignInWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        buildWebView(coordinator: context.coordinator)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        update(webView, coordinator: context.coordinator)
    }
}
#elseif os(macOS)
extension GoogleSignInWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        buildWebView(coordinator: context.coordinator)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        update(webView, coordinator: context.coordinator)
    }
}
#endif
#endif
