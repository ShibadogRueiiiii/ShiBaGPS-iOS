import SwiftUI

@main
struct LocusApp: App {
    @StateObject private var session = SpoofSession()
    @StateObject private var pairing = PairingStore()
    @StateObject private var library = LibraryStore()
    @StateObject private var runner = RouteRunner()
    @StateObject private var health = HealthManager()
    @StateObject private var auth = AuthManager()
    @StateObject private var field = FieldRegistryClient()
    @AppStorage(SetupGate.defaultsKey) private var setupComplete = false
    @AppStorage(ShibaDisclaimer.agreedVersionKey) private var disclaimerAgreedVersion = 0

    /// Map when setup finished, or when already paired outside this walkthrough.
    private var showMap: Bool {
        setupComplete || (pairing.hasPairingFile && !SetupGate.isInProgress)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if disclaimerAgreedVersion < ShibaDisclaimer.version {
                    DisclaimerView(requiresAgreement: true) {
                        disclaimerAgreedVersion = ShibaDisclaimer.version
                    }
                } else if showMap {
                    RootView()
                } else {
                    SetupFlowView(initialStep: SetupGate.initialStep(hasPairingFile: pairing.hasPairingFile)) {
                        SetupGate.markComplete()
                        setupComplete = true
                    }
                }
            }
            .environmentObject(session)
            .environmentObject(pairing)
            .environmentObject(library)
            .environmentObject(runner)
            .environmentObject(health)
            .environmentObject(auth)
            .environmentObject(field)
            .preferredColorScheme(.light)
            .onOpenURL { url in
                handleIncoming(url)
            }
            .onAppear {
                if !setupComplete, pairing.hasPairingFile, !SetupGate.isInProgress {
                    SetupGate.markComplete()
                    setupComplete = true
                }
            }
        }
    }

    private func handleIncoming(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["plist", "mobiledevicepairing", "mobiledevicepair"].contains(ext) {
            try? pairing.importPairing(from: url)
        } else if ext == "gpx" {
            // 路線名稱以來源檔名為準，不被 GPX 內部名稱蓋掉。
            if let coords = try? GPXCodec.parse(url), coords.count >= 2 {
                let name = url.deletingPathExtension().lastPathComponent
                library.addRoute(name: name, points: coords.map { ShibaCoord($0) })
            }
        }
    }
}

extension Notification.Name {
    static let locusImportGPX = Notification.Name("locusImportGPX")
}
