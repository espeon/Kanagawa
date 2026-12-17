import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum KanagawaFormFactor: Equatable, Sendable {
    case compact
    case duoPortrait
    case duoLandscape
    case padPortrait
    case padLandscape
    case desktop

    static func resolve(
        containerSize: CGSize,
        isPadIdiom: Bool = Self.currentIsPadIdiom,
        isDesktopOS: Bool = Self.currentIsDesktopOS
    ) -> KanagawaFormFactor {
        if isDesktopOS {
            return .desktop
        }

        let width = max(containerSize.width, 0)
        let height = max(containerSize.height, 0)
        let shortEdge = min(width, height)
        let isLandscape = width > height

        if isPadIdiom {
            if isLandscape && width >= 660 && height >= 560 {
                return .padLandscape
            }
            if width >= 500 {
                return .padPortrait
            }
            return .compact
        }

        // Unfolded iPhone Duo has a wide inner display (shortEdge >= 490), unlike candybar iPhones in landscape.
        if shortEdge >= 490 {
            return isLandscape ? .duoLandscape : .duoPortrait
        }

        return .compact
    }

    static var currentIsPadIdiom: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    static var currentIsDesktopOS: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}

struct KanagawaAdaptiveMetrics: Equatable, Sendable {
    let formFactor: KanagawaFormFactor
    let containerSize: CGSize

    init(containerSize: CGSize, formFactor: KanagawaFormFactor? = nil) {
        self.containerSize = containerSize
        self.formFactor = formFactor ?? KanagawaFormFactor.resolve(containerSize: containerSize)
    }

    var isDesktopStyle: Bool {
        formFactor == .desktop || formFactor == .padLandscape || (formFactor == .padPortrait && containerSize.width >= 680)
    }

    var isDuo: Bool {
        formFactor == .duoPortrait || formFactor == .duoLandscape
    }

    var isPad: Bool {
        formFactor == .padPortrait || formFactor == .padLandscape
    }

    var isWide: Bool {
        formFactor != .compact
    }

    var horizontalPadding: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape:
            28
        case .padPortrait:
            containerSize.width >= 680 ? 28 : 24
        case .duoPortrait, .duoLandscape:
            24
        case .compact:
            20
        }
    }

    var sectionSpacing: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape, .padPortrait:
            containerSize.width >= 680 || formFactor == .desktop ? 34 : 30
        case .duoPortrait, .duoLandscape:
            30
        case .compact:
            28
        }
    }

    var shelfSpacing: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape:
            18
        case .padPortrait, .duoPortrait, .duoLandscape:
            16
        case .compact:
            14
        }
    }

    var squareCardSize: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape:
            176
        case .padPortrait:
            containerSize.width >= 680 ? 176 : 164
        case .duoPortrait, .duoLandscape:
            164
        case .compact:
            152
        }
    }

    var circleCardSize: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape:
            156
        case .padPortrait:
            containerSize.width >= 680 ? 156 : 148
        case .duoPortrait, .duoLandscape:
            148
        case .compact:
            140
        }
    }

    var quickPicksRowCount: Int {
        switch formFactor {
        case .desktop, .padLandscape:
            4
        case .padPortrait, .duoPortrait:
            4
        case .duoLandscape, .compact:
            3
        }
    }

    var quickPicksTileWidth: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape:
            310
        case .padPortrait:
            containerSize.width >= 680 ? 310 : 296
        case .duoPortrait, .duoLandscape:
            296
        case .compact:
            280
        }
    }

    var jumpBackInCardWidth: CGFloat {
        switch formFactor {
        case .desktop, .padLandscape, .padPortrait:
            256
        case .duoPortrait, .duoLandscape:
            248
        case .compact:
            236
        }
    }

    var usesTwoPaneAlbumSplit: Bool {
        formFactor == .duoLandscape && containerSize.width >= 640
    }

    var usesSideBySideAlbumHeader: Bool {
        switch formFactor {
        case .desktop:
            containerSize.width >= 520
        case .padLandscape, .padPortrait, .duoPortrait:
            containerSize.width >= 520
        case .duoLandscape, .compact:
            false
        }
    }

    var usesWideAlbumTrackTable: Bool {
        switch formFactor {
        case .desktop:
            true
        case .padLandscape, .padPortrait, .duoPortrait:
            containerSize.width >= 600
        case .duoLandscape, .compact:
            false
        }
    }

    var usesAdaptiveGrid: Bool {
        switch formFactor {
        case .desktop, .padLandscape, .padPortrait, .duoPortrait, .duoLandscape:
            true
        case .compact:
            false
        }
    }

    var gridColumns: [GridItem] {
        switch formFactor {
        case .desktop, .padLandscape, .padPortrait:
            [GridItem(.adaptive(minimum: 168, maximum: 215), spacing: 20)]
        case .duoPortrait, .duoLandscape:
            [GridItem(.adaptive(minimum: 148, maximum: 192), spacing: 16)]
        case .compact:
            [
                GridItem(.flexible(), spacing: 16),
                GridItem(.flexible(), spacing: 16)
            ]
        }
    }

    static var defaultForCurrentPlatform: KanagawaAdaptiveMetrics {
        #if os(macOS)
        KanagawaAdaptiveMetrics(containerSize: CGSize(width: 1120, height: 760), formFactor: .desktop)
        #else
        let isPad = KanagawaFormFactor.currentIsPadIdiom
        return KanagawaAdaptiveMetrics(
            containerSize: isPad ? CGSize(width: 834, height: 1194) : CGSize(width: 402, height: 874),
            formFactor: isPad ? .padPortrait : .compact
        )
        #endif
    }
}

nonisolated enum KanagawaHingePosture: Equatable, Sendable {
    case flat
    case tabletop(angleDegrees: Double)

    var isTabletop: Bool {
        if case .tabletop = self { return true }
        return false
    }

    static func resolve(isPartiallyOpen: Bool, angleDegrees: Double) -> KanagawaHingePosture {
        guard isPartiallyOpen, angleDegrees >= 45, angleDegrees <= 145 else {
            return .flat
        }
        return .tabletop(angleDegrees: angleDegrees)
    }
}

extension EnvironmentValues {
    @Entry var kanagawaMetrics: KanagawaAdaptiveMetrics = .defaultForCurrentPlatform
    @Entry var kanagawaHingePosture: KanagawaHingePosture = .flat
}

private struct KanagawaAdaptiveContainerModifier: ViewModifier {
    @State private var measuredSize: CGSize = .zero

    func body(content: Content) -> some View {
        let fallback = KanagawaAdaptiveMetrics.defaultForCurrentPlatform
        let activeMetrics = measuredSize.width > 0
            ? KanagawaAdaptiveMetrics(containerSize: measuredSize)
            : fallback

        content
            .environment(\.kanagawaMetrics, activeMetrics)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { _, newSize in
                guard newSize.width > 0, newSize.height > 0 else { return }
                if abs(measuredSize.width - newSize.width) > 1 || abs(measuredSize.height - newSize.height) > 1 {
                    measuredSize = newSize
                }
            }
    }
}

private struct KanagawaHingePostureObserverModifier: ViewModifier {
    @State private var posture: KanagawaHingePosture = .flat

    func body(content: Content) -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content
                .environment(\.kanagawaHingePosture, posture)
                .onHingeChange { _, context in
                    let hinge = context.hinge
                    let resolved = KanagawaHingePosture.resolve(
                        isPartiallyOpen: hinge?.status == .partiallyOpen,
                        angleDegrees: hinge?.angle.degrees ?? 180
                    )
                    if resolved != posture {
                        withAnimation(.snappy(duration: 0.28)) {
                            posture = resolved
                        }
                    }
                }
        } else {
            content.environment(\.kanagawaHingePosture, .flat)
        }
        #else
        content.environment(\.kanagawaHingePosture, .flat)
        #endif
    }
}

extension View {
    func kanagawaAdaptiveContainer() -> some View {
        modifier(KanagawaAdaptiveContainerModifier())
    }

    func kanagawaHingePostureObserver() -> some View {
        modifier(KanagawaHingePostureObserverModifier())
    }

    @ViewBuilder
    func kanagawaCrossFadeTransition() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.navigationTransition(.crossFade)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
