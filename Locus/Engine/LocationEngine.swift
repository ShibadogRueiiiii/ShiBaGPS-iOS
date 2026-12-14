import Foundation
import idevice

enum LocationEngineError: LocalizedError {
    case invalidIP
    case pairingRead
    case tunnelCreate
    case remoteServer
    case simulationCreate
    case locationSet
    case locationClear
    case notActive

    var errorDescription: String? {
        switch self {
        case .invalidIP: return "通道 IP 格式不正確。"
        case .pairingRead: return "無法讀取 RPPairing 配對憑證，請重新配對或重新匯入配對檔。"
        case .tunnelCreate: return "無法開啟開發者通道：請確認迴圈隧道（LocalDevVPN／Clash Mi）已連線，且配對憑證有效（憑證被拒時會出現 Connection Reset）。"
        case .remoteServer: return "已連上通道，但 RemoteXPC 握手失敗，請重新連線迴圈隧道（LocalDevVPN／Clash Mi）後再試。"
        case .simulationCreate: return "無法開啟 Apple 定位模擬服務，請確認開發者模式已開啟。"
        case .locationSet: return "設定虛擬座標失敗。"
        case .locationClear: return "清除虛擬定位失敗。"
        case .notActive: return "目前沒有啟動中的定位模擬連線。"
        }
    }

    static func from(code: Int32) -> LocationEngineError {
        switch code {
        case 1: return .invalidIP
        case 2: return .pairingRead
        case 3: return .tunnelCreate
        case 9: return .remoteServer
        case 10: return .simulationCreate
        case 11: return .locationSet
        case 12: return .locationClear
        default: return .locationSet
        }
    }
}

/// Thin Swift wrapper around idevice’s DVT location simulation (injects into locationd).
enum LocationEngine {
    private static let queue = DispatchQueue(label: "com.chrismack.locus.location", qos: .userInitiated)

    private static var adapter: OpaquePointer?
    private static var handshake: OpaquePointer?
    private static var remoteServer: OpaquePointer?
    private static var locationSimulation: OpaquePointer?

    private static let ok: Int32 = 0
    private static let invalidIP: Int32 = 1
    private static let pairingRead: Int32 = 2
    private static let tunnelCreate: Int32 = 3
    private static let remoteServerCode: Int32 = 9
    private static let simulationCreate: Int32 = 10
    private static let locationSet: Int32 = 11
    private static let locationClear: Int32 = 12

    static var isSessionActive: Bool { locationSimulation != nil }

    /// 最近一次連線失敗的原始診斷（階段＋idevice 錯誤碼＋訊息），供握手失敗顯示。
    private(set) static var lastDiagnostic: String?

    private static func recordDiagnostic(stage: String, error: UnsafeMutablePointer<IdeviceFfiError>) {
        let code = error.pointee.code
        let subCode = error.pointee.sub_code
        var message = ""
        if let cMessage = error.pointee.message {
            message = String(cString: cMessage)
        }
        lastDiagnostic = "階段 \(stage)・idevice 錯誤碼 \(code)/\(subCode)"
            + (message.isEmpty ? "" : "・\(message)")
    }

    static func set(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Result<Void, LocationEngineError> {
        var result: Result<Void, LocationEngineError> = .failure(.locationSet)
        queue.sync {
            let code = setLocked(latitude: latitude, longitude: longitude, pairingPath: pairingPath, deviceIP: deviceIP)
            result = code == ok ? .success(()) : .failure(.from(code: code))
        }
        return result
    }

    static func clear() -> Result<Void, LocationEngineError> {
        var result: Result<Void, LocationEngineError> = .failure(.notActive)
        queue.sync {
            let code = clearLocked()
            result = code == ok ? .success(()) : .failure(.from(code: code))
        }
        return result
    }

    /// 通道握手測試：用配對憑證經本機迴圈通道建立開發者隧道（RPPairing 認證）
    /// → RemoteXPC → 定位模擬服務，但不設定座標。成功後保持連線暖機，
    /// 之後瞬移／路線直接沿用同一條連線。回傳耗時毫秒。
    static func handshake(pairingPath: String, deviceIP: String) -> Result<Int, LocationEngineError> {
        var result: Result<Int, LocationEngineError> = .failure(.tunnelCreate)
        queue.sync {
            let start = Date()
            let code = ensureSessionLocked(pairingPath: pairingPath, deviceIP: deviceIP)
            if code == ok {
                result = .success(Int(Date().timeIntervalSince(start) * 1000))
            } else {
                result = .failure(.from(code: code))
            }
        }
        return result
    }

    private static func cleanup() {
        if let locationSimulation {
            location_simulation_free(locationSimulation)
            self.locationSimulation = nil
        }
        if let remoteServer {
            remote_server_free(remoteServer)
            self.remoteServer = nil
        }
        if let handshake {
            rsd_handshake_free(handshake)
            self.handshake = nil
        }
        if let adapter {
            adapter_free(adapter)
            self.adapter = nil
        }
    }

    private static func setLocked(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Int32 {
        if let locationSimulation {
            if let err = location_simulation_set(locationSimulation, latitude, longitude) {
                idevice_error_free(err)
                cleanup()
            } else {
                return ok
            }
        }

        let ensureCode = ensureSessionLocked(pairingPath: pairingPath, deviceIP: deviceIP)
        guard ensureCode == ok else { return ensureCode }

        if let setError = location_simulation_set(locationSimulation, latitude, longitude) {
            idevice_error_free(setError)
            cleanup()
            return locationSet
        }
        return ok
    }

    /// 建立（或沿用）隧道＋定位模擬連線，不設定座標。
    private static func ensureSessionLocked(pairingPath: String, deviceIP: String) -> Int32 {
        if locationSimulation != nil { return ok }
        lastDiagnostic = nil

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(49152).bigEndian
        let inetResult = deviceIP.withCString { inet_pton(AF_INET, $0, &address.sin_addr) }
        guard inetResult == 1 else { return invalidIP }

        var pairingHandle: OpaquePointer?
        if let pairingError = pairingPath.withCString({ rp_pairing_file_read($0, &pairingHandle) }) {
            recordDiagnostic(stage: "rp_pairing_file_read", error: pairingError)
            idevice_error_free(pairingError)
            return pairingRead
        }
        guard let pairingHandle else { return pairingRead }
        defer { rp_pairing_file_free(pairingHandle) }

        let providerError = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                tunnel_create_rppairing(
                    $0,
                    socklen_t(MemoryLayout<sockaddr_in>.stride),
                    "LocusLocation",
                    pairingHandle,
                    nil,
                    nil,
                    &adapter,
                    &handshake
                )
            }
        }
        if let providerError {
            recordDiagnostic(stage: "tunnel_create_rppairing", error: providerError)
            idevice_error_free(providerError)
            cleanup()
            return tunnelCreate
        }

        if let remoteServerError = remote_server_connect_rsd(adapter, handshake, &remoteServer) {
            recordDiagnostic(stage: "remote_server_connect_rsd", error: remoteServerError)
            idevice_error_free(remoteServerError)
            cleanup()
            return remoteServerCode
        }

        if let simError = location_simulation_new(remoteServer, &locationSimulation) {
            recordDiagnostic(stage: "location_simulation_new", error: simError)
            idevice_error_free(simError)
            cleanup()
            return simulationCreate
        }
        // location_simulation_new consumes/owns remote server lifecycle alongside handle
        remoteServer = nil
        return ok
    }

    private static func clearLocked() -> Int32 {
        guard let locationSimulation else { return locationClear }
        let err = location_simulation_clear(locationSimulation)
        cleanup()
        if let err {
            idevice_error_free(err)
            return locationClear
        }
        return ok
    }
}
