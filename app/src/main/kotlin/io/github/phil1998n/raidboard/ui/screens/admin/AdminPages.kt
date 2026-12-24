// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.TerminalTarget

/** Eine Seite der Weboberfläche. Pfade wie in Unraid 7.4.1. */
class WebPage(val path: String, @param:StringRes val title: Int, @param:DrawableRes val icon: Int, @param:StringRes val text: Int? = null)

class PageGroup(@param:StringRes val title: Int?, val pages: List<WebPage>)

object AdminPages {
    val drives = WebPage("/Main", R.string.drives_manage, R.drawable.ic_hard_drives, R.string.drives_manage_text)
    val users = WebPage("/Users", R.string.users, R.drawable.ic_users, R.string.users_text)
    val apps = WebPage("/Apps", R.string.apps, R.drawable.ic_storefront, R.string.apps_text)
    val docker = WebPage("/Docker", R.string.docker_manage, R.drawable.ic_cube, R.string.docker_manage_text)
    val vms = WebPage("/VMs", R.string.vms_manage, R.drawable.ic_desktop, R.string.vms_manage_text)
    val plugins = WebPage("/Plugins", R.string.plugins, R.drawable.ic_puzzle_piece, R.string.plugins_text)
    val everything = WebPage("/Dashboard", R.string.web_ui_full, R.drawable.ic_browser, R.string.web_ui_full_text)
    val notifications = WebPage("/Settings/Notifications", R.string.set_notifications, R.drawable.ic_bell)
    val managementAccess = WebPage("/Settings/ManagementAccess", R.string.set_access, R.drawable.ic_shield_check)

    val settings = listOf(
        PageGroup(
            R.string.admin_system,
            listOf(
                managementAccess,
                WebPage("/Settings/Identification", R.string.set_identification, R.drawable.ic_pencil_simple),
                WebPage("/Settings/DateTime", R.string.set_date, R.drawable.ic_globe),
                WebPage("/Settings/DiskSettings", R.string.set_disks, R.drawable.ic_hard_drive),
                WebPage("/Settings/ShareSettings", R.string.set_shares, R.drawable.ic_folder),
                WebPage("/Settings/DockerSettings", R.string.set_docker, R.drawable.ic_cube),
                WebPage("/Settings/VMSettings", R.string.set_vms, R.drawable.ic_desktop),
                WebPage("/Settings/CPUset", R.string.set_cpu, R.drawable.ic_sliders_horizontal),
                WebPage("/Settings/PowerMode", R.string.set_power, R.drawable.ic_lightning),
                WebPage("/Settings/UPSsettings", R.string.set_ups, R.drawable.ic_power),
                WebPage("/Settings/BootParameters", R.string.set_boot, R.drawable.ic_terminal_window),
            ),
        ),
        PageGroup(
            R.string.set_services,
            listOf(
                WebPage("/Settings/NetworkSettings", R.string.set_network, R.drawable.ic_link_simple),
                WebPage("/Settings/SMB", R.string.set_smb, R.drawable.ic_folder),
                WebPage("/Settings/NFS", R.string.set_nfs, R.drawable.ic_folder),
                WebPage("/Settings/FTP", R.string.set_ftp, R.drawable.ic_folder),
                WebPage("/Settings/VPNmanager", R.string.set_vpn, R.drawable.ic_lock),
                WebPage("/Settings/Tailscale", R.string.set_tailscale, R.drawable.ic_lock),
                WebPage("/Settings/OutgoingProxy", R.string.set_proxy, R.drawable.ic_arrow_square_out),
                WebPage("/Settings/SyslogSettings", R.string.set_syslog, R.drawable.ic_archive),
            ),
        ),
        PageGroup(
            R.string.set_personal,
            listOf(
                notifications,
                WebPage("/Settings/Scheduler", R.string.set_scheduler, R.drawable.ic_arrow_clockwise),
                WebPage("/Settings/DisplaySettings", R.string.set_display, R.drawable.ic_moon),
                WebPage("/Tools/Language", R.string.set_language, R.drawable.ic_globe),
            ),
        ),
        PageGroup(null, listOf(WebPage("/Settings", R.string.set_all, R.drawable.ic_gear_six))),
    )

    val tools = listOf(
        PageGroup(
            null,
            listOf(
                WebPage("/Tools/Syslog", R.string.tool_syslog, R.drawable.ic_terminal_window),
                WebPage("/Tools/Diagnostics", R.string.tool_diagnostics, R.drawable.ic_download_simple),
                WebPage("/Tools/Processes", R.string.tool_processes, R.drawable.ic_lightning),
                WebPage("/Tools/HardwareProfile", R.string.tool_hardware, R.drawable.ic_info),
                WebPage("/Tools/SysDevs", R.string.tool_devices, R.drawable.ic_hard_drives),
                WebPage("/Tools/SysDrivers", R.string.tool_drivers, R.drawable.ic_wrench),
                WebPage("/Tools/NewPerms", R.string.tool_permissions, R.drawable.ic_shield_check),
                WebPage("/Tools/NewConfig", R.string.tool_new_config, R.drawable.ic_warning),
                WebPage("/Tools", R.string.tool_all, R.drawable.ic_wrench),
            ),
        ),
    )

    private val all = listOf(drives, users, apps, docker, vms, plugins, everything) + (settings + tools).flatMap { it.pages }

    fun containerPath(name: String): String {
        require(TerminalTarget.CONTAINER_NAME.matches(name))
        return "/Docker/UpdateContainer?xmlTemplate=edit:/boot/config/plugins/dockerMan/templates-user/my-$name.xml"
    }

    fun sharePath(name: String): String {
        require(Regex("[A-Za-z0-9 ._-]+").matches(name))
        return "/Shares/Share?name=${name.replace(" ", "%20")}"
    }

    fun titleOf(path: String): Int? = all.firstOrNull { it.path == path }?.title
}
