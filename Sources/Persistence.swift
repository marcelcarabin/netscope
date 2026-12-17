import Foundation
import AppKit
import UserNotifications

/// Small JSON files under ~/Library/Application Support/MNet.
enum Store {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("MNet", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
}

/// Optional root helper that makes hardware (MAC) addresses available again.
///
/// macOS gives ordinary apps an empty ARP table and no per-process traffic counters. Root still
/// sees both, so the helper is a launchd job with no code of its own: every five seconds it runs
/// the system `arp` and `nettop` tools and writes their output to two files that only the installing user can read.
/// Installing it asks for an administrator password.
enum ARPHelper {
    static let label = "local.netscope.arp"
    static let plistPath = "/Library/LaunchDaemons/local.netscope.arp.plist"
    static let outputDir = "/Library/Application Support/Netscope"
    static let outputPath = "/Library/Application Support/Netscope/arp.txt"

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistPath) }

    static let nettopPath = "/Library/Application Support/Netscope/nettop.txt"

    /// A file the helper wrote, if it is recent enough to trust.
    static func freshFile(_ path: String, maxAge: TimeInterval) -> (text: String, date: Date)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < maxAge,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return (text, date)
    }

    /// The helper's latest address table, if it was written within the last minute.
    static func freshTable() -> String? { freshFile(outputPath, maxAge: 60)?.text }

    /// The installing user's numeric id. The app runs as that user, so it can still read the files.
    private static let ownerID = getuid()

    private static var plist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(label)</string>
        <key>ProgramArguments</key><array>
        <string>/bin/sh</string><string>-c</string>
        <string>umask 077; /usr/sbin/arp -an > '\(outputDir)/arp.tmp' &amp;&amp; /usr/sbin/chown \(ownerID) '\(outputDir)/arp.tmp' &amp;&amp; /bin/mv -f '\(outputDir)/arp.tmp' '\(outputPath)'; /usr/bin/nettop -P -L 1 -x -J bytes_in,bytes_out > '\(outputDir)/nettop.tmp' &amp;&amp; /usr/sbin/chown \(ownerID) '\(outputDir)/nettop.tmp' &amp;&amp; /bin/mv -f '\(outputDir)/nettop.tmp' '\(nettopPath)'</string>
        </array>
        <key>StartInterval</key><integer>5</integer>
        <key>RunAtLoad</key><true/>
        </dict></plist>
        """
    }

    /// Runs a shell script as root through the standard macOS password dialog.
    private static func runAsAdmin(_ script: String) -> String? {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }

    /// Returns an error message, or nil on success.
    static func install() -> String? {
        let script = """
        /bin/mkdir -p '\(outputDir)' && /bin/chmod 755 '\(outputDir)' && \
        /bin/cat > '\(plistPath)' <<'NETSCOPE_EOF'
        \(plist)
        NETSCOPE_EOF
        /usr/sbin/chown root:wheel '\(plistPath)' && /bin/chmod 644 '\(plistPath)' && \
        (/bin/launchctl bootout system/\(label) 2>/dev/null; /bin/launchctl bootstrap system '\(plistPath)')
        """
        return runAsAdmin(script)
    }

    static func uninstall() -> String? {
        runAsAdmin("/bin/launchctl bootout system/\(label) 2>/dev/null; /bin/rm -f '\(plistPath)' '\(outputPath)' '\(nettopPath)'; /bin/rmdir '\(outputDir)' 2>/dev/null; true")
    }
}


enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func newDevices(_ devices: [LANDevice]) {
        let content = UNMutableNotificationContent()
        if devices.count == 1, let d = devices.first {
            content.title = "New device on your network"
            var parts: [String] = []
            for part in [d.name, d.ip, d.vendor].compactMap({ $0 }) where !parts.contains(part) { parts.append(part) }
            content.body = parts.joined(separator: " · ")
        } else {
            content.title = "\(devices.count) new devices on your network"
            content.body = devices.prefix(4).map(\.name).joined(separator: ", ")
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
