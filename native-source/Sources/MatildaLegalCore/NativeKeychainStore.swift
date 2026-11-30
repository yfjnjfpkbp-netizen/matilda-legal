import Foundation
import Security

public protocol NativeKeychainStoring: Sendable {
    func getData(scope: String, key: String) async throws -> Data?
    func setData(_ data: Data, scope: String, key: String) async throws
    func deleteData(scope: String, key: String) async throws
}

public enum NativeKeychainError: LocalizedError, Equatable {
    case invalidScope
    case invalidKey
    case operationFailed(operation: String, status: OSStatus, detail: String?)
    case invalidStoredValue

    public var errorDescription: String? {
        switch self {
        case .invalidScope:
            return "The legal credential scope is not valid."
        case .invalidKey:
            return "Only the matilda.tokens legal credential key is supported."
        case let .operationFailed(operation, status, detail):
            let suffix = detail.map { ": \($0)" } ?? ""
            return "Keychain \(operation) failed (OSStatus \(status))\(suffix)"
        case .invalidStoredValue:
            return "The scoped legal credential is not valid UTF-8."
        }
    }
}

/// The only native Keychain namespace used by the standalone legal app.
/// Queries and mutations are serialised by the actor and never fall back to disk.
public actor NativeKeychainStore: NativeKeychainStoring {
    public static let shared = NativeKeychainStore()
    public static let service = "com.maincode.matilda-legal.development.credentials"
    public static let tokensKey = "matilda.tokens"

    typealias CopyOperation = ([String: Any]) -> (OSStatus, Data?)
    typealias AddOperation = ([String: Any]) -> OSStatus
    typealias UpdateOperation = ([String: Any], [String: Any]) -> OSStatus
    typealias DeleteOperation = ([String: Any]) -> OSStatus

    private let copyOperation: CopyOperation
    private let addOperation: AddOperation
    private let updateOperation: UpdateOperation
    private let deleteOperation: DeleteOperation

    public init() {
        copyOperation = { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        }
        addOperation = { SecItemAdd($0 as CFDictionary, nil) }
        updateOperation = { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) }
        deleteOperation = { SecItemDelete($0 as CFDictionary) }
    }

    init(copy: @escaping CopyOperation, add: @escaping AddOperation, update: @escaping UpdateOperation, delete: @escaping DeleteOperation) {
        copyOperation = copy
        addOperation = add
        updateOperation = update
        deleteOperation = delete
    }

    public func getData(scope: String, key: String) async throws -> Data? {
        try Self.validate(scope: scope, key: key)
        var query = Self.baseQuery(scope: scope, key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = copyOperation(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw Self.error("read", status: status)
        }
        return data
    }

    public func setData(_ data: Data, scope: String, key: String) async throws {
        try Self.validate(scope: scope, key: key)
        let query = Self.baseQuery(scope: scope, key: key)
        let status = updateOperation(query, [kSecValueData as String: data])
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            var addition = query
            addition[kSecValueData as String] = data
            let addStatus = addOperation(addition)
            guard addStatus == errSecSuccess else {
                throw Self.error("write", status: addStatus)
            }
            return
        }
        throw Self.error("write", status: status)
    }

    public func deleteData(scope: String, key: String) async throws {
        try Self.validate(scope: scope, key: key)
        let status = deleteOperation(Self.baseQuery(scope: scope, key: key))
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Self.error("delete", status: status)
        }
    }

    public static func isValidScope(_ scope: String) -> Bool {
        let prefix = "matilda-legal-"
        guard scope.hasPrefix(prefix) else { return false }
        let suffix = scope.dropFirst(prefix.count)
        return suffix.count == 32 && suffix.allSatisfy { character in
            character.isASCII && (("0"..."9").contains(character) || ("a"..."f").contains(character))
        }
    }

    static func validate(scope: String, key: String) throws {
        guard isValidScope(scope) else { throw NativeKeychainError.invalidScope }
        guard key == tokensKey else { throw NativeKeychainError.invalidKey }
    }

    static func baseQuery(scope: String, key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(scope):\(key)",
        ]
    }

    private static func error(_ operation: String, status: OSStatus) -> NativeKeychainError {
        let detail = SecCopyErrorMessageString(status, nil) as String?
        return .operationFailed(operation: operation, status: status, detail: detail)
    }
}
