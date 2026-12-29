import Foundation
import Security

// Use the login keychain. No shared access group, cloud sync or defaults fallback.
enum Vault: String {
    case microsoft = "Microsoft Remote Play"
    case github = "GitHub release reader"

    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"com.lomoalb.capturegaming."+rawValue,
         kSecAttrAccount as String:"Capture Gaming"]
    }
    private func check(_ status:OSStatus) throws {
        if status != errSecSuccess {
            throw NSError(domain:NSOSStatusErrorDomain,code:Int(status),
                userInfo:[NSLocalizedDescriptionKey:"Keychain error (\(status)). Check access in Keychain Access."])
        }
    }
    func read() throws -> String? {
        var q=query
        q[kSecReturnData as String]=true
        q[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        let status=SecItemCopyMatching(q as CFDictionary,&item)
        if status == errSecItemNotFound {return nil}
        try check(status)
        guard let data=item as? Data, let value=String(data:data,encoding:.utf8), !value.isEmpty else {throw CocoaError(.fileReadCorruptFile)}
        return value
    }
    func save(_ value:String) throws {
        let data=[kSecValueData as String:Data(value.utf8)]
        let status=SecItemUpdate(query as CFDictionary,data as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging(data){_,b in b} as CFDictionary,nil))
        } else {try check(status)}
    }
    func remove() throws {
        let status=SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound {try check(status)}
    }
}
