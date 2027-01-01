// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Made-up server for the App Store pictures. Simulator only, never in a release build.
enum StoreSamples {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-RBStoreSamples") }

    private static let containers: [(name: String, image: String, running: Bool, update: Bool, port: Int)] = [
        ("photos", "home/photos:v2", true, false, 2283), ("movies", "home/movies:v10", true, true, 8096),
        ("music", "home/music:v4", true, false, 4533), ("documents", "home/documents:v2", true, false, 8010),
        ("smarthome", "home/smarthome:2026.12", true, true, 8123), ("recipes", "home/recipes:v1", true, false, 9925),
        ("passwords", "home/passwords:v1", true, false, 8222), ("backup", "home/backup:v3", false, false, 8200)
    ]

    static func row(_ op: String) -> String? {
        let info = #""id":"info:tower","versions":{"core":{"unraid":"7.3.1","api":"4.37.12"}}"#
        let now = Date.now.timeIntervalSince1970
        switch op {
        case "Identity": return #""info":{\#(info),"os":{"hostname":"Tower"}}"#
        case "System":
            let up = Date(timeIntervalSinceNow: -1_987_200).ISO8601Format(), cpu = 17 + Int(now / 5) % 7
            return #""info":{\#(info),"os":{"hostname":"Tower","uptime":"\#(up)"}},"metrics":{"cpu":{"percentTotal":\#(cpu)},"memory":{"total":"34359738368","available":"19756849562","percentTotal":42.5}}"#
        case "Array":
            let disks = [(1, 12, 8.9, 33), (2, 12, 7.4, 34), (3, 8, 5.1, 0), (4, 8, 3.8, 32)].map { n, size, used, heat in
                let total = size * 976_562_500, taken = Int(used * 976_562_500)
                return #"{"id":"d\#(n)","name":"disk\#(n)","fsSize":"\#(total)","fsUsed":"\#(taken)","fsFree":"\#(total - taken)","numErrors":"0","temp":\#(heat == 0 ? "null" : "\(heat)"),"isSpinning":\#(heat != 0)}"#
            }.joined(separator: ",")
            return #"""
            "array":{"id":"a1","state":"STARTED","capacity":{"kilobytes":{"total":"39062500000","used":"24609375000","free":"14453125000"}},
            "disks":[\#(disks)],"parities":[{"id":"p1","name":"parity","size":"11718750000","temp":35,"numErrors":"0","isSpinning":true}],
            "caches":[{"id":"c1","name":"cache","fsSize":"1953125000","fsFree":"1230468750","fsUsed":"722656250","temp":41,"numErrors":"0","isSpinning":true}],
            "parityCheckStatus":{"status":"COMPLETED","errors":0}}
            """#
        case "Temperatures":
            return #""metrics":{"temperature":{"sensors":[{"type":"CPU_PACKAGE","current":{"value":44,"unit":"CELSIUS"}}]}}"#
        case "Containers", "ContainersBasic":
            let rows = containers.enumerated().map { n, c in
                #"{"id":"docker:\#(n + 1)","names":["/\#(c.name)"],"state":"\#(c.running ? "RUNNING" : "EXITED")","image":"\#(c.image)","isUpdateAvailable":\#(c.update),"autoStart":\#(c.running),"status":"\#(c.running ? "Up 3 weeks" : "Exited (0) 2 days ago")","webUiUrl":"https://tower.invalid/","ports":[{"privatePort":\#(c.port),"publicPort":\#(c.port),"type":"TCP"}]}"#
            }
            return #""docker":{"containers":[\#(rows.joined(separator: ","))]}"#
        case "VirtualMachines":
            return #""vms":{"domains":[{"id":"vm:1","name":"Windows 11","state":"RUNNING"},{"id":"vm:2","name":"Ubuntu","state":"RUNNING"},{"id":"vm:3","name":"Test","state":"SHUTOFF"}]}"#
        case "Network":
            let down = Int(now.truncatingRemainder(dividingBy: 1_000_000) * 11_800_000), sent = Int(now.truncatingRemainder(dividingBy: 1_000_000) * 2_300_000)
            return #""info":{"id":"info:tower","networkInterfaces":[{"name":"eth0","speed":2500,"ipAddress":"192.0.2.10"}]},"metrics":{"network":[{"id":"n1","name":"eth0","operstate":"up","bytesReceived":"\#(down)","bytesSent":"\#(sent)"}]}"#
        case "Ups":
            return #""upsDevices":[{"name":"UPS","status":"ONLINE","battery":{"chargeLevel":100,"estimatedRuntime":2760},"power":{"loadPercentage":18,"currentPower":96}}]"#
        case "Shares":
            let rows = [("appdata", 38, 1260), ("documents", 210, 14800), ("media", 15800, 14800), ("music", 640, 14800), ("photos", 1900, 14800)].enumerated().map { n, s in
                #"{"id":"s\#(n)","name":"\#(s.0)","free":"\#(s.2 * 976_562)","used":"\#(s.1 * 976_562)","cache":\#(s.0 == "appdata")}"#
            }
            return #""shares":[\#(rows.joined(separator: ","))]"#
        case "ParityHistory":
            let rows = [(6, 82_400, "145.6 MB/s"), (37, 81_900, "146.5 MB/s"), (68, 83_100, "144.4 MB/s")].map { days, time, speed in
                #"{"date":"\#(Date(timeIntervalSinceNow: Double(days) * -86_400).ISO8601Format())","status":"COMPLETED","errors":0,"duration":\#(time),"speed":"\#(speed)"}"#
            }
            return #""parityHistory":[\#(rows.joined(separator: ","))]"#
        case "NotificationList": return #""notifications":{"list":[]}"#
        default: return nil
        }
    }
}
#endif
