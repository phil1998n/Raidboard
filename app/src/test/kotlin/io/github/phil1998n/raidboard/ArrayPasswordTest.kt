// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.content.Context
import android.net.ConnectivityManager
import android.view.WindowManager
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction.Kind
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.components.ActionConfirmation
import io.github.phil1998n.raidboard.ui.state.Confirmation
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowDialog

@RunWith(AndroidJUnit4::class)
class ArrayPasswordSheetTest {
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    /** Ob Platten verschlüsselt sind, steht erst fest, wenn das Blatt schon offen ist. */
    @Test fun screenshotsAreBlockedOnceThePasswordFieldAppears() {
        val flag = WindowManager.LayoutParams.FLAG_SECURE
        var secure by mutableStateOf(false)
        var question by mutableStateOf(Confirmation(ServerAction.StartArray(), "1", "Tower", checking = true))
        compose.setContent {
            LaunchedEffect(secure) { if (secure) compose.activity.window.addFlags(flag) else compose.activity.window.clearFlags(flag) }
            RaidboardTheme { ActionConfirmation(question, "Tower", {}, {}, { secure = it }) }
        }
        compose.waitForIdle()
        question = question.copy(checking = false, encryptedDisks = true)
        compose.waitForIdle()
        assertTrue("Activity", compose.activity.window.attributes.flags and flag != 0)
        assertTrue("Blatt", ShadowDialog.getLatestDialog().window!!.attributes.flags and flag != 0)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class ArrayPasswordAndBatchTest {
    @get:Rule val folder = TemporaryFolder()

    /** Zugestimmt wurde dem offenen Versand im Netz zu Hause, nicht in dem, das danach kam. */
    @Test fun consentForTheOpenPasswordEndsWithTheNetwork() = FakeUnraid().use { unraid ->
        Dispatchers.setMain(Dispatchers.Unconfined)
        unraid.server.start()
        unraid.roles = """["ADMIN"]"""
        unraid.arrayPassword = "geheim"
        unraid.arrayState = "STOPPED"
        val connectivity = ApplicationProvider.getApplicationContext<Context>().getSystemService(ConnectivityManager::class.java)
        val container = AppContainer(folder.root, ReversingCipher)
        container.watchNetwork(connectivity)
        val model = ServerViewModel(container)
        try {
            runBlocking {
                container.store.saveServer(Server("1", "Eins", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true)
                val watching = launch(Dispatchers.Default) { model.access.collect {} }
                withTimeout(15_000) { model.access.first { it.permissions.data != null } }
                model.request(ServerAction.StartArray())
                assertTrue(withTimeout(15_000) { model.confirmation.first { it?.checking == false } }!!.unencryptedConnection)
                val before = connectivity.activeNetwork
                @Suppress("DEPRECATION")
                shadowOf(connectivity).setActiveNetworkInfo(connectivity.getNetworkInfo(ConnectivityManager.TYPE_WIFI))
                assertNotEquals(before, connectivity.activeNetwork)
                shadowOf(connectivity).networkCallbacks.forEach { it.onAvailable(connectivity.activeNetwork!!) }
                val results = container.connection.value!!.results
                val result = async(start = CoroutineStart.UNDISPATCHED) { runCatching { withTimeout(8_000) { results.first() } } }
                model.confirm("geheim")
                result.await()
                watching.cancel()
            }
            assertFalse("StartEncryptedArray" in unraid.operations)
        } finally {
            model.viewModelScope.cancel()
            Dispatchers.resetMain()
        }
    }

    /** „Nur ansehen“ mitten in einer Sammelaktion stoppt den Rest. */
    @Test fun viewOnlyStopsARunningBatch() = FakeUnraid().use { unraid ->
        unraid.server.start()
        unraid.roles = """["ADMIN"]"""
        var viewOnly = false
        var calls = 0
        unraid.answers["ContainerRestart"] = { calls++; viewOnly = true; FakeUnraid.data("""{"docker":{"restart":{"id":"c1"}}}""") }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val connection = ServerConnection(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), scope, { viewOnly })
        runBlocking {
            connection.refreshPermissions()
            val result = async(start = CoroutineStart.UNDISPATCHED) { withTimeout(15_000) { connection.results.first() } }
            connection.run(ServerAction.ContainerBatch(Kind.RESTART, listOf("a", "b", "c").map { ServerAction.ContainerAction(it, it, Kind.RESTART) }))
            result.await()
        }
        scope.cancel()
        assertEquals(1, calls)
    }
}
