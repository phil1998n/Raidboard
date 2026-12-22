package io.github.phil1998n.raidboard.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.ui.graphics.Color
import io.github.phil1998n.raidboard.R

/** Bekannte Programme und Betriebssysteme. Die Farben sind so abgedunkelt, dass weiße Logos lesbar bleiben. */
data class Brand(@param:DrawableRes val logo: Int, val color: Color, val keys: List<String>, val systemOnly: Boolean = false)

private val brands = listOf(
    Brand(R.drawable.logo_plex, Color(0xFFB48500), listOf("plex")),
    Brand(R.drawable.logo_sonarr, Color(0xFF2596BE), listOf("sonarr")),
    Brand(R.drawable.logo_radarr, Color(0xFFAF8A27), listOf("radarr")),
    Brand(R.drawable.logo_qbittorrent, Color(0xFF2F67BA), listOf("qbittorrent")),
    Brand(R.drawable.logo_transmission, Color(0xFFD70008), listOf("transmission")),
    Brand(R.drawable.logo_portainer, Color(0xFF0F99C9), listOf("portainer")),
    Brand(R.drawable.logo_grafana, Color(0xFFE76200), listOf("grafana")),
    Brand(R.drawable.logo_prometheus, Color(0xFFE6522C), listOf("prometheus")),
    Brand(R.drawable.logo_influxdb, Color(0xFF1C93D1), listOf("influxdb", "influx")),
    Brand(R.drawable.logo_postgresql, Color(0xFF4169E1), listOf("postgresql", "postgres")),
    Brand(R.drawable.logo_redis, Color(0xFFFF4438), listOf("redis")),
    Brand(R.drawable.logo_mongodb, Color(0xFF47A248), listOf("mongodb", "mongo")),
    Brand(R.drawable.logo_mysql, Color(0xFF4479A1), listOf("mysql")),
    Brand(R.drawable.logo_pihole, Color(0xFF96060C), listOf("pihole")),
    Brand(R.drawable.logo_nginx, Color(0xFF009639), listOf("nginx")),
    Brand(R.drawable.logo_nginxproxymanager, Color(0xFFF15833), listOf("nginxproxymanager")),
    Brand(R.drawable.logo_traefikproxy, Color(0xFF2298B7), listOf("traefikproxy", "traefik")),
    Brand(R.drawable.logo_gitea, Color(0xFF609926), listOf("gitea")),
    Brand(R.drawable.logo_forgejo, Color(0xFFCB7530), listOf("forgejo")),
    Brand(R.drawable.logo_gitlab, Color(0xFFE36122), listOf("gitlab")),
    Brand(R.drawable.logo_wordpress, Color(0xFF21759B), listOf("wordpress")),
    Brand(R.drawable.logo_ghost, Color(0xFF15171A), listOf("ghost")),
    Brand(R.drawable.logo_emby, Color(0xFF49A243), listOf("emby")),
    Brand(R.drawable.logo_tailscale, Color(0xFF242424), listOf("tailscale")),
    Brand(R.drawable.logo_wireguard, Color(0xFF88171A), listOf("wireguard")),
    Brand(R.drawable.logo_cloudflare, Color(0xFFDA721C), listOf("cloudflare", "cloudflared")),
    Brand(R.drawable.logo_duplicati, Color(0xFF1E3A8A), listOf("duplicati")),
    Brand(R.drawable.logo_minio, Color(0xFFC72E49), listOf("minio")),
    Brand(R.drawable.logo_elasticsearch, Color(0xFF005571), listOf("elasticsearch", "elastic")),
    Brand(R.drawable.logo_n8n, Color(0xFFCE748A), listOf("n8n")),
    Brand(R.drawable.logo_nodered, Color(0xFF8F0000), listOf("nodered")),
    Brand(R.drawable.logo_eclipsemosquitto, Color(0xFF3C5280), listOf("eclipsemosquitto", "mosquitto")),
    Brand(R.drawable.logo_homebridge, Color(0xFF491F59), listOf("homebridge")),
    Brand(R.drawable.logo_zigbee2mqtt, Color(0xFFAF8422), listOf("zigbee2mqtt")),
    Brand(R.drawable.logo_audiobookshelf, Color(0xFF82612C), listOf("audiobookshelf")),
    Brand(R.drawable.logo_calibreweb, Color(0xFF399885), listOf("calibreweb")),
    Brand(R.drawable.logo_uptimekuma, Color(0xFF41A064), listOf("uptimekuma")),
    Brand(R.drawable.logo_authentik, Color(0xFFFD4B2D), listOf("authentik")),
    Brand(R.drawable.logo_authelia, Color(0xFF113155), listOf("authelia")),
    Brand(R.drawable.logo_keycloak, Color(0xFF4D4D4D), listOf("keycloak")),
    Brand(R.drawable.logo_owncloud, Color(0xFF041E42), listOf("owncloud")),
    Brand(R.drawable.logo_seafile, Color(0xFFCE7A00), listOf("seafile")),
    Brand(R.drawable.logo_vaultwarden, Color(0xFF2A2A2A), listOf("vaultwarden")),
    Brand(R.drawable.logo_freshrss, Color(0xFF0062BE), listOf("freshrss")),
    Brand(R.drawable.logo_actualbudget, Color(0xFF6B46C1), listOf("actualbudget", "actualserver")),
    Brand(R.drawable.logo_mealie, Color(0xFFCE7521), listOf("mealie")),
    Brand(R.drawable.logo_ollama, Color(0xFF2A2A2A), listOf("ollama")),
    Brand(R.drawable.logo_syncthing, Color(0xFF0891D1), listOf("syncthing")),
    Brand(R.drawable.logo_ubiquiti, Color(0xFF0559C9), listOf("ubiquiti", "unifi")),
    Brand(R.drawable.logo_steam, Color(0xFF2A2A2A), listOf("steam"), systemOnly = true),
    Brand(R.drawable.logo_ubuntu, Color(0xFFE95420), listOf("ubuntu"), systemOnly = true),
    Brand(R.drawable.logo_debian, Color(0xFFA81D33), listOf("debian"), systemOnly = true),
    Brand(R.drawable.logo_archlinux, Color(0xFF1793D1), listOf("archlinux", "arch"), systemOnly = true),
    Brand(R.drawable.logo_fedora, Color(0xFF4891C4), listOf("fedora"), systemOnly = true),
    Brand(R.drawable.logo_almalinux, Color(0xFF2A2A2A), listOf("almalinux"), systemOnly = true),
    Brand(R.drawable.logo_rockylinux, Color(0xFF0D9D6D), listOf("rockylinux"), systemOnly = true),
    Brand(R.drawable.logo_alpinelinux, Color(0xFF0D597F), listOf("alpinelinux"), systemOnly = true),
    Brand(R.drawable.logo_truenas, Color(0xFF0095D5), listOf("truenas"), systemOnly = true),
    Brand(R.drawable.logo_proxmox, Color(0xFFD96A00), listOf("proxmox"), systemOnly = true),
    Brand(R.drawable.logo_opnsense, Color(0xFFE44A20), listOf("opnsense"), systemOnly = true),
    Brand(R.drawable.logo_pfsense, Color(0xFF212121), listOf("pfsense"), systemOnly = true),
    Brand(R.drawable.logo_freebsd, Color(0xFFAB2B28), listOf("freebsd"), systemOnly = true),
    Brand(R.drawable.logo_nixos, Color(0xFF5277C3), listOf("nixos"), systemOnly = true),
    Brand(R.drawable.logo_kalilinux, Color(0xFF557C94), listOf("kalilinux"), systemOnly = true),
    Brand(R.drawable.logo_linuxmint, Color(0xFF6C9935), listOf("linuxmint"), systemOnly = true),
    Brand(R.drawable.logo_apple, Color(0xFF2A2A2A), listOf("apple"), systemOnly = true),
    Brand(R.drawable.logo_linux, Color(0xFFAD8816), listOf("linux"), systemOnly = true),
    Brand(R.drawable.logo_jellyfin, Color(0xFF0093C6), listOf("jellyfin")),
    Brand(R.drawable.logo_nextcloud, Color(0xFF0082C9), listOf("nextcloud")),
    Brand(R.drawable.logo_homeassistant, Color(0xFF1298C3), listOf("homeassistant", "hass")),
    Brand(R.drawable.logo_immich, Color(0xFF4250AF), listOf("immich")),
    Brand(R.drawable.logo_adguard, Color(0xFF53985A), listOf("adguard")),
    Brand(R.drawable.logo_mariadb, Color(0xFF003545), listOf("mariadb")),
    Brand(R.drawable.logo_paperlessngx, Color(0xFF17541F), listOf("paperlessngx", "paperless")),
    Brand(R.drawable.logo_frigate, Color(0xFF2A2A2A), listOf("frigate")),
    Brand(R.drawable.logo_windows, Color(0xFF0067B8), listOf("windows", "win11", "win10"), systemOnly = true),
)

private fun String.plain() = lowercase().filter(Char::isLetterOrDigit)

private fun find(text: String, candidates: List<Brand>): Brand? {
    val plain = text.plain()
    return candidates
        .flatMap { brand -> brand.keys.filter { it in plain }.map { it to brand } }
        .maxByOrNull { (key, _) -> key.length }?.second
}

/** Sucht erst im Namen, dann im Image. Der Herausgeber im Image zählt nicht, sonst wäre alles von linuxserver ein Linux. */
fun containerBrand(name: String, image: String): Brand? {
    val apps = brands.filterNot { it.systemOnly }
    return find(name, apps) ?: find(image.substringAfterLast('/').substringBefore(':').substringBefore('@'), apps)
}

fun systemBrand(name: String): Brand? = find(name, brands)
