import Open2FACore
import Foundation

@main
struct ReviewCore {
    static func main() async throws {
        for (name, issuer) in [("team:alice",""),("alice","prod:GitHub")] {
            let item = OTPAuthURL(name: name, issuer: issuer, secret: "MY")
            let restored = try OTPAuthURL(string: item.uri)
            print("label", (name, issuer), "result", (restored.name, restored.issuer), "same", item == restored)
        }
        let original = AccountData(id: "A", type: .HOTP, name: "test", issuer: "demo",
                                   secret: Data(repeating: 1, count: 16), counter: 1)
        var replacement = original
        replacement.secret = Data(repeating: 2, count: 16)
        let secondAccount = AccountData(id: "B", type: .HOTP, name: "test", issuer: "demo",
                                        secret: original.secret, counter: 25)
        let plan = ImportPlan(incoming: [replacement, secondAccount], existing: [original])
        print("added", plan.added.count, "updated", plan.updates.count, "skipped", plan.skipped,
              "counter for new secret", plan.updates.first?.counter as Any)
        let first = "Caf\u{e9}-bridge-2026"
        let second = "Cafe\u{301}-bridge-2026"
        let salt = Data(repeating: 1, count:16)
        let a = try await VaultCryptography.deriveKey(password:first, salt:salt, iterations: BackupWriter.iterations)
        let b = try await VaultCryptography.deriveKey(password:second, salt:salt, iterations: BackupWriter.iterations)
        print("confirmation", first == second, "same key", a == b)
        let accounts = (0..<20000).map { AccountData(name: "row-\($0)", issuer: String(repeating: "s",count: 1050), secret: Data(repeating: 6, count: 16)) }
        let file = try await BackupWriter.seal(accounts: accounts, password: first)
        let data = try JSONEncoder().encode(file)
        print("export",data.count,"limit",BackupReader.byteLimit)
        do {
            let restored = try await BackupReader.read(data, password: first)
            print("read count",restored.accounts.count)
        } catch { print("read", error) }
    }
}
