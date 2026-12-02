import Foundation
import Security
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.backgroundColor = .white
        window.makeKeyAndVisible()
        self.window = window

        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.count == 4,
              ["seed", "retire", "reopen"].contains(arguments[1]),
              let nonce = UUID(uuidString: arguments[2]),
              let bundle = Bundle.main.bundleIdentifier,
              bundle.hasPrefix("com.example.vf.synthetic."),
              arguments[3].hasSuffix(".\(bundle).probe") else { return true }
        let phase = arguments[1]
        let group = arguments[3]
        let service = "com.example.vf.Fixture." + nonce.uuidString
        let current = Data("fixture-current".utf8)
        let retired = Data("fixture-retired".utf8)
        let sample = Data("fixture-value".utf8)
        let stale = Data("fixture-stale-write".utf8)

        func query(_ account: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrSynchronizable as String: false
            ]
        }

        func add(_ account: String) -> OSStatus {
            var attributes = query(account)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            attributes[kSecAttrGeneric as String] = current
            attributes[kSecValueData as String] = sample
            return SecItemAdd(attributes as CFDictionary, nil)
        }

        func matching(_ account: String, token: Data) -> CFDictionary {
            var attributes = query(account)
            attributes[kSecAttrGeneric as String] = token
            return attributes as CFDictionary
        }

        func update(_ account: String, _ attributes: [String: Any]) -> OSStatus {
            SecItemUpdate(matching(account, token: current), attributes as CFDictionary)
        }

        func delete(_ account: String) -> OSStatus {
            SecItemDelete(query(account) as CFDictionary)
        }

        func status(_ account: String) -> OSStatus {
            var attributes = query(account)
            attributes[kSecReturnAttributes as String] = true
            attributes[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            return SecItemCopyMatching(attributes as CFDictionary, &result)
        }

        var results = [String: Int32]()
        switch phase {
        case "seed":
            results["seedSlot"] = add("slot")
            results["seedOverflow"] = add("overflow")
            results["seedControl"] = add("control")
            results["liveUpdate"] = update("slot", [kSecValueData as String: sample])
            let lock = NSLock()
            var outcomes = [OSStatus]()
            DispatchQueue.concurrentPerform(iterations: 2) { _ in
                let result = update("control", [kSecAttrGeneric as String: retired])
                lock.lock()
                outcomes.append(result)
                lock.unlock()
            }
            results["competingOldToken"] = outcomes.min()
            results["firstConditionalUpdate"] = outcomes.max()
        case "retire":
            results["retireSlot"] = update("slot", [kSecAttrGeneric as String: retired])
            results["retireOverflow"] = update("overflow", [kSecAttrGeneric as String: retired])
            results["oldTokenAfterFence"] = update("slot", [kSecValueData as String: stale])
            results["purgeSlot"] = delete("slot")
            results["overflowBeforeInterruption"] = status("overflow")
        case "reopen":
            results["oldTokenAfterRestart"] = update("slot", [kSecValueData as String: stale])
            results["oldTokenOnPendingPurge"] = update("overflow", [kSecValueData as String: stale])
            results["slotAfterRestart"] = status("slot")
            results["purgeRemainingSlot"] = delete("overflow")
            results["remainingSlotAfterPurge"] = status("overflow")
            results["controlBeforeCleanup"] = status("control")
            results["purgeControl"] = delete("control")
        default:
            return true
        }

        // The receipt contains only statuses. It never serializes item data.
        if let statusData = try? JSONSerialization.data(withJSONObject: results),
           let output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? statusData.write(to: output.appendingPathComponent("status-\(nonce.uuidString)-\(phase).json"), options: .atomic)
        }
        return true
    }
}
