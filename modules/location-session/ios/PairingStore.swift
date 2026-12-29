import Foundation
import Security
import CryptoKit

// Only the public wrapping key and the encrypted reply cross the file-sharing
// boundary. The unwrapped identity never goes through React Native or Documents.
final class PairingStore {
  private let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "jp.rozin.location.remote",
    kSecAttrAccount as String: "paired-host"
  ]
  private var transferKey: SecKey?
  private(set) var fingerprint: String?
  private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  private var request: URL { directory.appendingPathComponent("Location-request.der") }
  private var response: URL { directory.appendingPathComponent("Location-response.bin") }

  func read() throws -> Data? {
    var read = query
    read[kSecReturnData as String] = true
    var value: CFTypeRef?
    let status = SecItemCopyMatching(read as CFDictionary, &value)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = value as? Data else {
      throw SessionIssue("Keychainを読み取れません。端末のロックと署名を確認してください")
    }
    return data
  }

  func cancel() {
    transferKey = nil
    fingerprint = nil
    try? FileManager.default.removeItem(at: request)
    try? FileManager.default.removeItem(at: response)
  }

  func prepare() throws {
    cancel()
    guard try read() == nil else { throw SessionIssue("登録済みです。変更するには先に削除してください") }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
      kSecAttrKeySizeInBits as String: 2048
    ]
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
          let publicKey = SecKeyCopyPublicKey(key),
          let bytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
      throw SessionIssue("取込用の一時鍵を作成できません")
    }
    try bytes.write(to: request, options: [.atomic, .completeFileProtection])
    transferKey = key
    fingerprint = SHA256.hash(data: bytes).prefix(6).map { String(format: "%02X", $0) }.joined()
  }

  func receive() throws {
    guard let key = transferKey else { throw SessionIssue("USB取込を準備してください") }
    let values = try? response.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
    guard values?.isRegularFile == true, values?.isSymbolicLink != true,
          values?.fileSize == SecKeyGetBlockSize(key) else {
      throw SessionIssue("転送データが見つかりません。PC側の転送完了後に取り込んでください")
    }
    let wrapped = try Data(contentsOf: response)
    guard let payload = SecKeyCreateDecryptedData(key, .rsaEncryptionOAEPSHA256, wrapped as CFData, nil) as Data?,
          payload.count == 68, let identifier = String(data: payload.suffix(36), encoding: .utf8),
          UUID(uuidString: identifier) != nil else {
      throw SessionIssue("転送データが無効です。準備からやり直してください")
    }
    let signing = try Curve25519.Signing.PrivateKey(rawRepresentation: payload.prefix(32))
    let fields: [String: Any] = ["identifier": identifier, "private_key": signing.rawRepresentation,
                                 "public_key": signing.publicKey.rawRepresentation]
    let record = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
    var item = query
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    item[kSecValueData as String] = record
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
      throw SessionIssue("Keychainに保存できません。再署名の設定を確認してください")
    }
    cancel()
  }

  func remove() throws {
    cancel()
    let result = SecItemDelete(query as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else {
      throw SessionIssue("Keychainから削除できません")
    }
  }
}
