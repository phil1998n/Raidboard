// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Local monochrome assets and lookup order from Android 1.3 Brands.kt.
/// Program names and artwork identify installed software only.
struct ServiceBrand {
    let name: String
    let rgb: Int
    let aliases: [String]
    let systemOnly: Bool

    static let all: [ServiceBrand] = [
        .init(name: "plex", rgb: 0xB48500, aliases: ["plex"], systemOnly: false),
        .init(name: "sonarr", rgb: 0x2596BE, aliases: ["sonarr"], systemOnly: false),
        .init(name: "radarr", rgb: 0xAF8A27, aliases: ["radarr"], systemOnly: false),
        .init(name: "qbittorrent", rgb: 0x2F67BA, aliases: ["qbittorrent"], systemOnly: false),
        .init(name: "transmission", rgb: 0xD70008, aliases: ["transmission"], systemOnly: false),
        .init(name: "portainer", rgb: 0x0F99C9, aliases: ["portainer"], systemOnly: false),
        .init(name: "grafana", rgb: 0xE76200, aliases: ["grafana"], systemOnly: false),
        .init(name: "prometheus", rgb: 0xE6522C, aliases: ["prometheus"], systemOnly: false),
        .init(name: "influxdb", rgb: 0x1C93D1, aliases: ["influxdb", "influx"], systemOnly: false),
        .init(name: "postgresql", rgb: 0x4169E1, aliases: ["postgresql", "postgres"], systemOnly: false),
        .init(name: "redis", rgb: 0xFF4438, aliases: ["redis"], systemOnly: false),
        .init(name: "mongodb", rgb: 0x47A248, aliases: ["mongodb", "mongo"], systemOnly: false),
        .init(name: "mysql", rgb: 0x4479A1, aliases: ["mysql"], systemOnly: false),
        .init(name: "pihole", rgb: 0x96060C, aliases: ["pihole"], systemOnly: false),
        .init(name: "nginx", rgb: 0x009639, aliases: ["nginx"], systemOnly: false),
        .init(name: "nginxproxymanager", rgb: 0xF15833, aliases: ["nginxproxymanager"], systemOnly: false),
        .init(name: "traefikproxy", rgb: 0x2298B7, aliases: ["traefikproxy", "traefik"], systemOnly: false),
        .init(name: "gitea", rgb: 0x609926, aliases: ["gitea"], systemOnly: false),
        .init(name: "forgejo", rgb: 0xCB7530, aliases: ["forgejo"], systemOnly: false),
        .init(name: "gitlab", rgb: 0xE36122, aliases: ["gitlab"], systemOnly: false),
        .init(name: "wordpress", rgb: 0x21759B, aliases: ["wordpress"], systemOnly: false),
        .init(name: "ghost", rgb: 0x15171A, aliases: ["ghost"], systemOnly: false),
        .init(name: "emby", rgb: 0x49A243, aliases: ["emby"], systemOnly: false),
        .init(name: "tailscale", rgb: 0x242424, aliases: ["tailscale"], systemOnly: false),
        .init(name: "wireguard", rgb: 0x88171A, aliases: ["wireguard"], systemOnly: false),
        .init(name: "cloudflare", rgb: 0xDA721C, aliases: ["cloudflare", "cloudflared"], systemOnly: false),
        .init(name: "duplicati", rgb: 0x1E3A8A, aliases: ["duplicati"], systemOnly: false),
        .init(name: "minio", rgb: 0xC72E49, aliases: ["minio"], systemOnly: false),
        .init(name: "elasticsearch", rgb: 0x005571, aliases: ["elasticsearch", "elastic"], systemOnly: false),
        .init(name: "n8n", rgb: 0xCE748A, aliases: ["n8n"], systemOnly: false),
        .init(name: "nodered", rgb: 0x8F0000, aliases: ["nodered"], systemOnly: false),
        .init(name: "eclipsemosquitto", rgb: 0x3C5280, aliases: ["eclipsemosquitto", "mosquitto"], systemOnly: false),
        .init(name: "homebridge", rgb: 0x491F59, aliases: ["homebridge"], systemOnly: false),
        .init(name: "zigbee2mqtt", rgb: 0xAF8422, aliases: ["zigbee2mqtt"], systemOnly: false),
        .init(name: "audiobookshelf", rgb: 0x82612C, aliases: ["audiobookshelf"], systemOnly: false),
        .init(name: "calibreweb", rgb: 0x399885, aliases: ["calibreweb"], systemOnly: false),
        .init(name: "uptimekuma", rgb: 0x41A064, aliases: ["uptimekuma"], systemOnly: false),
        .init(name: "authentik", rgb: 0xFD4B2D, aliases: ["authentik"], systemOnly: false),
        .init(name: "authelia", rgb: 0x113155, aliases: ["authelia"], systemOnly: false),
        .init(name: "owncloud", rgb: 0x041E42, aliases: ["owncloud"], systemOnly: false),
        .init(name: "seafile", rgb: 0xCE7A00, aliases: ["seafile"], systemOnly: false),
        .init(name: "vaultwarden", rgb: 0x2A2A2A, aliases: ["vaultwarden"], systemOnly: false),
        .init(name: "freshrss", rgb: 0x0062BE, aliases: ["freshrss"], systemOnly: false),
        .init(name: "actualbudget", rgb: 0x6B46C1, aliases: ["actualbudget", "actualserver"], systemOnly: false),
        .init(name: "mealie", rgb: 0xCE7521, aliases: ["mealie"], systemOnly: false),
        .init(name: "ollama", rgb: 0x2A2A2A, aliases: ["ollama"], systemOnly: false),
        .init(name: "syncthing", rgb: 0x0891D1, aliases: ["syncthing"], systemOnly: false),
        .init(name: "ubiquiti", rgb: 0x0559C9, aliases: ["ubiquiti", "unifi"], systemOnly: false),
        .init(name: "steam", rgb: 0x2A2A2A, aliases: ["steam"], systemOnly: true),
        .init(name: "ubuntu", rgb: 0xE95420, aliases: ["ubuntu"], systemOnly: true),
        .init(name: "debian", rgb: 0xA81D33, aliases: ["debian"], systemOnly: true),
        .init(name: "archlinux", rgb: 0x1793D1, aliases: ["archlinux", "arch"], systemOnly: true),
        .init(name: "almalinux", rgb: 0x2A2A2A, aliases: ["almalinux"], systemOnly: true),
        .init(name: "rockylinux", rgb: 0x0D9D6D, aliases: ["rockylinux"], systemOnly: true),
        .init(name: "alpinelinux", rgb: 0x0D597F, aliases: ["alpinelinux"], systemOnly: true),
        .init(name: "truenas", rgb: 0x0095D5, aliases: ["truenas"], systemOnly: true),
        .init(name: "proxmox", rgb: 0xD96A00, aliases: ["proxmox"], systemOnly: true),
        .init(name: "opnsense", rgb: 0xE44A20, aliases: ["opnsense"], systemOnly: true),
        .init(name: "pfsense", rgb: 0x212121, aliases: ["pfsense"], systemOnly: true),
        .init(name: "freebsd", rgb: 0xAB2B28, aliases: ["freebsd"], systemOnly: true),
        .init(name: "nixos", rgb: 0x5277C3, aliases: ["nixos"], systemOnly: true),
        .init(name: "kalilinux", rgb: 0x557C94, aliases: ["kalilinux"], systemOnly: true),
        .init(name: "linuxmint", rgb: 0x6C9935, aliases: ["linuxmint"], systemOnly: true),
        .init(name: "apple", rgb: 0x2A2A2A, aliases: ["apple"], systemOnly: true),
        .init(name: "linux", rgb: 0xAD8816, aliases: ["linux"], systemOnly: true),
        .init(name: "jellyfin", rgb: 0x0093C6, aliases: ["jellyfin"], systemOnly: false),
        .init(name: "nextcloud", rgb: 0x0082C9, aliases: ["nextcloud"], systemOnly: false),
        .init(name: "homeassistant", rgb: 0x1298C3, aliases: ["homeassistant", "hass"], systemOnly: false),
        .init(name: "immich", rgb: 0x4250AF, aliases: ["immich"], systemOnly: false),
        .init(name: "adguard", rgb: 0x53985A, aliases: ["adguard"], systemOnly: false),
        .init(name: "mariadb", rgb: 0x003545, aliases: ["mariadb"], systemOnly: false),
        .init(name: "paperlessngx", rgb: 0x17541F, aliases: ["paperlessngx", "paperless"], systemOnly: false),
        .init(name: "frigate", rgb: 0x2A2A2A, aliases: ["frigate"], systemOnly: false),
    ]

    static func find(_ name: String, image: String? = nil, system: Bool = false) -> Self? {
        func match(_ text: String) -> Self? {
            let plain = text.lowercased().filter { $0.isLetter || $0.isNumber }
            var best: Self?
            var length = 0
            for brand in all where system || !brand.systemOnly {
                for alias in brand.aliases where alias.count > length && plain.contains(alias) {
                    length = alias.count
                    best = brand
                }
            }
            return best
        }
        if let result = match(name) { return result }
        guard !system, let image else { return nil }
        let last = image.components(separatedBy: "/").last ?? ""
        return match(String(last.prefix { $0 != ":" && $0 != "@" }))
    }
}
