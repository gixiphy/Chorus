#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// 密文綁定的位置。搬到別的服務、時間或裝置就解不開。
public struct QuotaAccountBinding: Equatable, Sendable {
    public var sender: String
    public var recipient: String
    public var service: QuotaService
    public var capturedAt: Int64

    public init(sender: String, recipient: String, service: QuotaService, capturedAt: Int64) {
        self.sender = sender
        self.recipient = recipient
        self.service = service
        self.capturedAt = capturedAt
    }

    var authenticatedData: Data {
        Data("v\(QuotaSyncFile.version)|\(sender)|\(recipient)|\(service.rawValue)|\(capturedAt)".utf8)
    }
}

// shortcut: 公鑰與寄件者都沒有驗證。能寫入這個 iCloud Drive 的人可以放入自己的公鑰，
// 下次更新就收到帳號 ID 與 workspace 名稱，也能偽造別台的額度與帳號。內容不含憑證；
// 要擋住這點時改用配對金鑰。
public enum QuotaAccountCrypto {
    public static let maxPlaintextBytes = 256
    private static let keyBytes = 32
    private static let tagBytes = 16
    private static let info = Data("chorus-quota-account-v1".utf8)

    private struct Payload: Codable {
        var id: String
        var name: String?
    }

    public static func makePrivateKey() -> Data {
        Curve25519.KeyAgreement.PrivateKey().rawRepresentation
    }

    public static func publicKey(for privateKey: Data) -> Data? {
        (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey))?.publicKey.rawRepresentation
    }

    public static func isValidPublicKey(_ key: Data) -> Bool {
        key.count == keyBytes && (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key)) != nil
    }

    static func isPlausibleBox(_ box: Data) -> Bool {
        box.count > keyBytes + tagBytes && box.count <= keyBytes + tagBytes + maxPlaintextBytes
    }

    public static func seal(_ account: QuotaAccount, to publicKey: Data, binding: QuotaAccountBinding) -> Data? {
        guard !account.id.isEmpty,
              let plaintext = try? JSONEncoder().encode(Payload(id: account.id, name: account.name)),
              plaintext.count <= maxPlaintextBytes,
              let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey),
              var sender = try? HPKE.Sender(recipientKey: recipient, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info),
              let sealed = try? sender.seal(plaintext, authenticating: binding.authenticatedData)
        else { return nil }
        return sender.encapsulatedKey + sealed
    }

    public static func open(_ box: Data, with privateKey: Data, binding: QuotaAccountBinding) -> QuotaAccount? {
        guard isPlausibleBox(box),
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey),
              var recipient = try? HPKE.Recipient(privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                                  info: info, encapsulatedKey: Data(box.prefix(keyBytes))),
              let plaintext = try? recipient.open(Data(box.dropFirst(keyBytes)), authenticating: binding.authenticatedData),
              let payload = try? JSONDecoder().decode(Payload.self, from: plaintext),
              !payload.id.isEmpty
        else { return nil }
        return QuotaAccount(id: payload.id, name: payload.name)
    }
}
