// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslCertificate
import android.net.http.SslError
import android.os.Build
import android.os.Message
import android.view.ViewGroup
import android.webkit.*
import android.widget.FrameLayout
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.CreateDocument
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.net.ServerUrl
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.web.PlainGate
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.BrowserSession
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.io.OutputStream
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

class WebUiActions(
    val onSessionExpired: () -> Unit,
    /** Fremde Seiten öffnet der Browser, nicht Raidboard. */
    val onExternal: (String) -> Unit,
    val onDownload: suspend (url: String, target: OutputStream) -> ApiFailure?,
    /** Beginnt nach einem Fehler mit einer frischen Webansicht von vorn. */
    val onRestart: () -> Unit,
    val onBack: () -> Unit,
)

/** Unraids Weboberfläche mit der Sitzung der App. Zugelassen ist nur der eigene Server. */
@Composable
fun WebUiScreen(
    title: String, path: String, session: BrowserSession, actions: WebUiActions, modifier: Modifier = Modifier,
    /** Kehrt zurück, sobald das Handy in einem anderen Netz ist. */
    awaitNetworkChange: suspend () -> Unit = { awaitCancellation() },
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val current by rememberUpdatedState(actions)
    var progress by remember { mutableIntStateOf(0) }
    var canGoBack by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<Int?>(null) }
    var notice by remember { mutableStateOf<Int?>(null) }
    var pendingDownload by remember { mutableStateOf<String?>(null) }
    var fileCallback by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }

    val chooseFile = rememberLauncherForActivityResult(StartActivityForResult()) { result ->
        fileCallback?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data))
        fileCallback = null
    }
    val saveFile = rememberLauncherForActivityResult(CreateDocument("application/octet-stream")) { target ->
        val url = pendingDownload
        pendingDownload = null
        if (target != null && url != null) scope.launch {
            val saved = withContext(Dispatchers.IO) {
                runCatching { context.contentResolver.openOutputStream(target)?.use { current.onDownload(url, it) == null } }.getOrNull() == true
            }
            notice = if (saved) R.string.download_saved else R.string.download_failed
        }
    }
    val browser = remember(session) {
        runCatching {
            ServerBrowser(context, session, object : ServerBrowser.Listener {
                override fun onProgress(percent: Int) { progress = percent }
                override fun onHistory(back: Boolean) { canGoBack = back }
                override fun onProblem(text: Int?) { problem = text }
                override fun onSessionExpired() = current.onSessionExpired()
                override fun onExternal(url: String) = current.onExternal(url)
                override fun onDownload(url: String, fileName: String) {
                    pendingDownload = url
                    try {
                        saveFile.launch(fileName)
                    } catch (_: ActivityNotFoundException) {
                        pendingDownload = null
                        notice = R.string.download_failed
                    }
                }
                override fun onChooseFile(params: WebChromeClient.FileChooserParams, callback: ValueCallback<Array<Uri>>): Boolean {
                    fileCallback?.onReceiveValue(null)
                    fileCallback = callback
                    return try {
                        chooseFile.launch(params.createIntent())
                        true
                    } catch (_: ActivityNotFoundException) {
                        fileCallback = null
                        false
                    }
                }
            })
        }.getOrNull() // Während eines Updates der System-Webansicht fehlt sie kurz.
    }
    DisposableEffect(browser) {
        browser?.open(path)
        onDispose { browser?.close() }
    }
    LaunchedEffect(browser) {
        if (session.address.isEncrypted) return@LaunchedEffect // Dort beweist das Zertifikat, dass es noch derselbe Server ist.
        awaitNetworkChange()
        // Unter derselben Adresse kann jetzt ein fremdes Gerät antworten. Erst schließen, dann neu prüfen und öffnen.
        browser?.close()
        current.onRestart()
    }
    BackHandler(canGoBack) { browser?.goBack() }

    Column(modifier.fillMaxSize().background(Raid.colors.background).windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            RoundButton(R.drawable.ic_x, stringResource(R.string.web_ui_close), actions.onBack, size = 48.dp)
            Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            RoundButton(R.drawable.ic_arrow_clockwise, stringResource(R.string.web_ui_reload), { if (problem == null && browser != null) browser.reload() else actions.onRestart() }, size = 48.dp)
        }
        if (progress in 1..99) LinearProgressIndicator({ progress / 100f }, Modifier.fillMaxWidth().height(3.dp), color = Orange, trackColor = Raid.colors.soft)
        notice?.let { Muted(stringResource(it), Modifier.padding(horizontal = 16.dp, vertical = 8.dp).semantics { liveRegion = LiveRegionMode.Polite }) }
        val message = problem ?: R.string.web_ui_missing.takeIf { browser == null }
        if (message != null) Box(Modifier.padding(16.dp)) { MessageCard(R.drawable.ic_warning, null, stringResource(message)) }
        else if (browser != null) key(browser) { AndroidView({ browser.view }, Modifier.weight(1f).fillMaxWidth()) }
    }
}

/**
 * Webansicht, die an genau einen Server gebunden ist. Sie bekommt keine JavaScript-Schnittstelle zur App und keinen
 * Zugriff auf Dateien. Beim Schließen verschwinden Cookies, Verlauf und Zwischenspeicher.
 * Cookies und der Umweg für http gelten für die ganze App, deshalb ist immer nur eine offen.
 */
@SuppressLint("SetJavaScriptEnabled")
internal class ServerBrowser(private val context: Context, private val session: BrowserSession, private val listener: Listener) {
    interface Listener {
        fun onProgress(percent: Int)
        fun onHistory(back: Boolean)
        fun onProblem(text: Int?)
        fun onSessionExpired()
        fun onExternal(url: String)
        fun onDownload(url: String, fileName: String)
        fun onChooseFile(params: WebChromeClient.FileChooserParams, callback: ValueCallback<Array<Uri>>): Boolean
    }

    private val base = session.address.url
    private val cookies = CookieManager.getInstance()
    /** Ohne HTTPS verbindet die Webansicht nur durch ihn, nie selbst. */
    private val gate = session.connect?.let { connect -> requireNotNull(base.toHttpUrlOrNull()).let { PlainGate(it.host, it.port, connect) } }
    /** Unten die Hauptseite, darüber Fenster, die sie öffnet, etwa Terminal und VM-Bildschirm. */
    private val pages = ArrayDeque<WebView>()
    val view = FrameLayout(context)

    init {
        try {
            add(create())
        } catch (e: Throwable) {
            gate?.close()
            throw e
        }
    }

    fun open(path: String) {
        // Bei einem schnellen Seitenwechsel wird die alte Seite sonst erst nach dem Öffnen der neuen geschlossen.
        current?.takeIf { it !== this }?.close()
        current = this
        if (gate == null) return if (session.address.isEncrypted) load(path) else listener.onProblem(R.string.web_ui_failed)
        // Ohne diesen Umweg ginge die root-Sitzung ungeprüft hinaus. Eine Webansicht, die ihn nicht kennt, bekommt sie nicht.
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE) || !WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE_REVERSE_BYPASS)) {
            return listener.onProblem(R.string.web_ui_outdated)
        }
        val host = requireNotNull(base.toHttpUrlOrNull()).host.let { if (':' in it) "[$it]" else it }
        // Umgekehrte Liste: Genau dieser Name läuft durch den Durchgang, alles andere verbindet wie sonst.
        val config = ProxyConfig.Builder().addProxyRule("http://127.0.0.1:${gate.port}").addBypassRule(host).setReverseBypassEnabled(true).build()
        ProxyController.getInstance().setProxyOverride(config, ContextCompat.getMainExecutor(context)) { load(path) }
    }

    private fun load(path: String) {
        // Reste einer früheren Sitzung dürfen nicht zu diesem Server gelangen.
        cookies.removeAllCookies {
            if (pages.isEmpty()) return@removeAllCookies
            val secure = if (session.address.isEncrypted) "; Secure" else ""
            cookies.setCookie(base, "${session.cookie}; Path=/; HttpOnly; SameSite=Strict$secure") { pages.firstOrNull()?.loadUrl(base + path) }
        }
    }

    fun reload() {
        pages.lastOrNull()?.reload()
    }

    fun goBack() {
        val top = pages.lastOrNull() ?: return
        if (top.canGoBack()) top.goBack() else if (pages.size > 1) remove(top)
    }

    /** Räumt nur auf, was noch dieser Seite gehört. Eine inzwischen geöffnete behält ihren Umweg und ihre Cookies. */
    fun close() {
        while (pages.isNotEmpty()) pages.removeLast().let { page ->
            view.removeView(page)
            page.stopLoading()
            page.clearCache(true)
            page.clearSslPreferences()
            page.destroy()
        }
        gate?.close()
        if (current !== this) return
        current = null
        if (gate != null) {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
                ProxyController.getInstance().clearProxyOverride(ContextCompat.getMainExecutor(context)) {}
            }
        }
        cookies.removeAllCookies(null)
        WebStorage.getInstance().deleteAllData()
    }

    private fun add(page: WebView) {
        pages.addLast(page)
        view.addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        report()
    }

    private fun remove(page: WebView) {
        if (pages.size < 2 || !pages.remove(page)) return
        view.removeView(page)
        page.destroy()
        report()
    }

    private fun report() = listener.onHistory(pages.size > 1 || pages.lastOrNull()?.canGoBack() == true)

    private fun isOwn(url: String) = url.toHttpUrlOrNull()?.let(ServerUrl::baseOf) == base

    private fun create() = WebView(context).apply {
        settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            setGeolocationEnabled(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            // openTerminal() und der VM-Bildschirm brauchen eigene Fenster.
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
            // Schickt sonst Adressen des eigenen Servers zur Prüfung an Google.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) safeBrowsingEnabled = false
        }
        cookies.setAcceptThirdPartyCookies(this, false)
        webViewClient = Client()
        webChromeClient = Chrome()
        setDownloadListener { url, _, disposition, mime, _ ->
            if (isOwn(url)) listener.onDownload(url, URLUtil.guessFileName(url, disposition, mime))
        }
    }

    private inner class Client : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (!request.isForMainFrame) return false
            val url = request.url.toString()
            return when {
                isOwn(url) && request.url.path == "/login" -> true.also { listener.onSessionExpired() }
                isOwn(url) || url == "about:blank" -> false
                else -> {
                    // Andere Schemata wie intent: könnten Apps auf dem Handy starten.
                    if (request.url.scheme == "https" || request.url.scheme == "http") listener.onExternal(url)
                    // Ein eigenes Fenster nur für einen fremden Link bliebe sonst leer stehen.
                    if (view.url == null || view.url == "about:blank") view.post { remove(view) }
                    true
                }
            }
        }

        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
            // Umleitungen nach einem Formular meldet Android nicht über shouldOverrideUrlLoading.
            if (!isOwn(url) && url != "about:blank") {
                view.stopLoading()
                listener.onProblem(R.string.web_ui_failed)
            } else if (Uri.parse(url).path == "/login") {
                view.stopLoading()
                listener.onSessionExpired()
            }
        }

        override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) = report()

        @SuppressLint("WebViewClientOnReceivedSslError")
        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            // Nur genau das Zertifikat, das die Person für diese Adresse bestätigt hat.
            val pinned = session.address.pinnedCertificate
            if (pinned != null && isOwn(error.url) && error.certificate.toX509()?.sha256() == pinned) handler.proceed()
            else {
                handler.cancel()
                if (isOwn(error.url)) listener.onProblem(R.string.web_ui_certificate)
            }
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame && view === pages.firstOrNull()) listener.onProblem(R.string.web_ui_failed)
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            // Ohne diese Antwort beendet Android die ganze App.
            listener.onProblem(R.string.web_ui_failed)
            return true
        }
    }

    private inner class Chrome : WebChromeClient() {
        override fun onProgressChanged(view: WebView, newProgress: Int) {
            if (view === pages.lastOrNull()) listener.onProgress(newProgress)
        }

        override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
            if (pages.size >= MAX_WINDOWS) return false
            val page = create()
            add(page)
            (resultMsg.obj as WebView.WebViewTransport).webView = page
            resultMsg.sendToTarget()
            return true
        }

        override fun onCloseWindow(window: WebView) = remove(window)

        override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams) =
            listener.onChooseFile(params, callback)
    }

    private companion object {
        const val MAX_WINDOWS = 4
        /** Die offene Seite. Nur auf dem Haupt-Thread. */
        @SuppressLint("StaticFieldLeak") private var current: ServerBrowser? = null
    }
}

private fun SslCertificate.toX509(): X509Certificate? {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return x509Certificate
    val encoded = SslCertificate.saveState(this).getByteArray("x509-certificate") ?: return null
    return runCatching { CertificateFactory.getInstance("X.509").generateCertificate(encoded.inputStream()) as X509Certificate }.getOrNull()
}
