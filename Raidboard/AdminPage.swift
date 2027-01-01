// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct AdminPage: Identifiable, Sendable {
    enum Target: Sendable {
        case server
        case share(Share)
        case template(Overview.Service)
    }

    let path: String
    private let key: String
    var title: LocalizedStringKey { LocalizedStringKey(key) }
    let target: Target
    var id: String { path }

    var symbol: String {
        switch path {
        case "/Dashboard": "macwindow"
        case "/Main", "/Tools/SysDevs", "/Settings/DiskSettings": "internaldrive"
        case "/Users": "person.2"
        case "/Apps": "storefront"
        case "/Docker", "/Settings/DockerSettings": "shippingbox"
        case "/VMs", "/Settings/VMSettings": "desktopcomputer"
        case "/Plugins": "puzzlepiece.extension"
        case "/Settings/ManagementAccess", "/Tools/NewPerms": "checkmark.shield"
        case "/Settings/Identification": "pencil"
        case "/Settings/DateTime", "/Tools/Language": "globe"
        case "/Settings/ShareSettings", "/Settings/SMB", "/Settings/NFS", "/Settings/FTP": "folder"
        case "/Settings/CPUset": "slider.horizontal.3"
        case "/Settings/PowerMode", "/Tools/Processes": "bolt"
        case "/Settings/UPSsettings": "power"
        case "/Settings/BootParameters", "/Tools/Syslog": "terminal"
        case "/Settings/NetworkSettings": "network"
        case "/Settings/VPNmanager", "/Settings/Tailscale": "lock"
        case "/Settings/OutgoingProxy": "arrow.up.right.square"
        case "/Settings/SyslogSettings": "archivebox"
        case "/Settings/Notifications": "bell"
        case "/Settings/Scheduler": "clock"
        case "/Settings/DisplaySettings": "moon"
        case "/Tools/Diagnostics": "arrow.down.to.line"
        case "/Tools/HardwareProfile": "info.circle"
        case "/Tools/NewConfig": "exclamationmark.triangle"
        case "/Tools", "/Tools/SysDrivers": "wrench.adjustable"
        default: "gearshape"
        }
    }

    private init(_ path: String, _ title: String, target: Target = .server) {
        self.path = path
        key = title
        self.target = target
    }

    // Mirrors the fixed entries from Android's AdminPages.kt.
    static let groups: [(String, [Self])] = [
        ("Server", [
            Self("/Dashboard", "Admin.web_ui_full"),
            Self("/Main", "Admin.drives_manage"),
            Self("/Users", "Admin.users")
        ]),
        ("Software", [
            Self("/Apps", "Admin.apps"),
            Self("/Docker", "Admin.docker_manage"),
            Self("/VMs", "Admin.vms_manage"),
            Self("/Plugins", "Admin.plugins")
        ]),
        ("System", [
            Self("/Settings/ManagementAccess", "Admin.set_access"),
            Self("/Settings/Identification", "Admin.set_identification"),
            Self("/Settings/DateTime", "Admin.set_date"),
            Self("/Settings/DiskSettings", "Admin.set_disks"),
            Self("/Settings/ShareSettings", "Admin.set_shares"),
            Self("/Settings/DockerSettings", "Admin.set_docker"),
            Self("/Settings/VMSettings", "Admin.set_vms"),
            Self("/Settings/CPUset", "Admin.set_cpu"),
            Self("/Settings/PowerMode", "Admin.set_power"),
            Self("/Settings/UPSsettings", "Admin.set_ups"),
            Self("/Settings/BootParameters", "Admin.set_boot")
        ]),
        ("Services", [
            Self("/Settings/NetworkSettings", "Admin.set_network"),
            Self("/Settings/SMB", "Admin.set_smb"),
            Self("/Settings/NFS", "Admin.set_nfs"),
            Self("/Settings/FTP", "Admin.set_ftp"),
            Self("/Settings/VPNmanager", "Admin.set_vpn"),
            Self("/Settings/Tailscale", "Admin.set_tailscale"),
            Self("/Settings/OutgoingProxy", "Admin.set_proxy"),
            Self("/Settings/SyslogSettings", "Admin.set_syslog")
        ]),
        ("Settings", [
            Self("/Settings/Notifications", "Admin.set_notifications"),
            Self("/Settings/Scheduler", "Admin.set_scheduler"),
            Self("/Settings/DisplaySettings", "Admin.set_display"),
            Self("/Tools/Language", "Admin.set_language"),
            Self("/Settings", "Admin.set_all")
        ]),
        ("Tools", [
            Self("/Tools/Syslog", "Admin.tool_syslog"),
            Self("/Tools/Diagnostics", "Admin.tool_diagnostics"),
            Self("/Tools/Processes", "Admin.tool_processes"),
            Self("/Tools/HardwareProfile", "Admin.tool_hardware"),
            Self("/Tools/SysDevs", "Admin.tool_devices"),
            Self("/Tools/SysDrivers", "Admin.tool_drivers"),
            Self("/Tools/NewPerms", "Admin.tool_permissions"),
            Self("/Tools/NewConfig", "Admin.tool_new_config"),
            Self("/Tools", "Admin.tool_all")
        ])
    ]
    static let all = groups.flatMap(\.1)
    static var dashboard: Self { groups[0].1[0] }

    static func templatePath(_ name: String) -> String? {
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]*/) != nil else { return nil }
        return "/Docker/UpdateContainer?xmlTemplate=edit:/boot/config/plugins/dockerMan/templates-user/my-\(name).xml"
    }

    static func sharePath(_ name: String) -> String? {
        guard name.wholeMatch(of: /[A-Za-z0-9 ._-]+/) != nil,
              name.trimmingCharacters(in: .whitespaces) == name, ![".", ".."].contains(name) else { return nil }
        return "/Shares/Share?name=" + name.replacingOccurrences(of: " ", with: "%20")
    }

    static func share(_ row: Share) -> Self? {
        guard let name = row.rawName, let path = sharePath(name) else { return nil }
        return Self(path, "Edit share in Unraid", target: .share(row))
    }

    static func template(_ row: Overview.Service) -> Self? {
        guard let path = templatePath(row.name) else { return nil }
        return Self(path, "Edit container template", target: .template(row))
    }

    func matches(_ value: Overview) -> Bool {
        switch target {
        case .server: return true
        case .share(let row):
            guard let items = value.shares.items, let name = row.rawName else { return false }
            return items.filter { $0.rawName == name }.count == 1 &&
                items.contains { $0.id.utf8.elementsEqual(row.id.utf8) && $0.rawName == name }
        case .template(let row):
            return value.canReadContainers && value.dockerAvailable &&
                value.containers.filter { $0.name == row.name }.count == 1 &&
                value.containers.contains(where: row.sameDetail)
        }
    }

    func url(on endpoint: ServerEndpoint) -> URL? {
        guard let page = URL(string: path, relativeTo: endpoint.url)?.absoluteURL,
              Self.allows(page, on: endpoint) else { return nil }
        return page
    }

    static func allows(_ page: URL, on endpoint: ServerEndpoint) -> Bool {
        endpoint.url.scheme == "https" && page.scheme == "https" && page.host == endpoint.url.host &&
            (page.port ?? 443) == (endpoint.url.port ?? 443) && page.user == nil && page.password == nil
    }
}
