// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.auth.AuthorizationFlow
import io.github.phil1998n.raidboard.data.failureOrNull
import io.github.phil1998n.raidboard.data.net.ServerUrl
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.CertificateInfo
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import java.util.UUID
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

data class AddServerUiState(
    val step: Step = Step.Address,
    val addressInput: String = "",
    val invalidAddress: Boolean = false,
    val allowControl: Boolean = true,
    val busy: Boolean = false,
    val waitingForBrowser: Boolean = false,
    val failure: ApiFailure? = null,
    /** Die App ergänzt bei einem vorhandenen Server die Adresse für unterwegs. */
    val addsRemoteAddress: Boolean = false,
    val finished: Boolean = false,
) {
    sealed interface Step {
        data object Address : Step
        data class Certificate(val url: String, val certificate: CertificateInfo) : Step
        data class Redirect(val from: String, val to: String) : Step
        /** HTTP: Der Schlüssel wird erst nach ausdrücklichem Ja gesendet. */
        data class Unencrypted(val address: ServerAddress) : Step
        data class Key(val address: ServerAddress) : Step
    }
}

class AddServerViewModel(
    private val container: AppContainer,
    private val extendServerId: String?,
    /** Text der Seite, die der Browser nach der Freigabe zeigt. */
    private val browserDoneText: String,
) : ViewModel() {
    private val state = MutableStateFlow(AddServerUiState(addsRemoteAddress = extendServerId != null))
    val uiState: StateFlow<AddServerUiState> = state.asStateFlow()

    private var job: Job? = null
    private var authorization: AuthorizationFlow? = null

    fun setAddress(text: String) = state.update { it.copy(addressInput = text, invalidAddress = false, failure = null) }
    fun setAllowControl(allowed: Boolean) = state.update { it.copy(allowControl = allowed) }

    fun checkAddress() {
        val candidates = ServerUrl.candidates(state.value.addressInput)
        if (candidates.isEmpty()) return state.update { it.copy(invalidAddress = true) }
        probe(candidates.map { ServerAddress(it) })
    }

    fun trustCertificate() {
        val step = state.value.step as? AddServerUiState.Step.Certificate ?: return
        probe(listOf(ServerAddress(step.url, step.certificate.sha256)))
    }

    fun followRedirect() {
        val step = state.value.step as? AddServerUiState.Step.Redirect ?: return
        probe(listOf(ServerAddress(step.to)))
    }

    fun acceptUnencrypted() {
        val step = state.value.step as? AddServerUiState.Step.Unencrypted ?: return
        cancelWork()
        job = viewModelScope.launch { useAddress(step.address) }
    }

    /** Zurück zum Adressfeld. `false`, wenn der Assistent schon dort ist. */
    fun back(): Boolean {
        if (state.value.step == AddServerUiState.Step.Address) return false
        cancelWork()
        state.update { it.copy(step = AddServerUiState.Step.Address, failure = null) }
        return true
    }

    /** Startet die Freigabe und liefert die Seite, die im Browser geöffnet werden soll. */
    fun startAuthorization(onKeyReceived: () -> Unit): String? {
        val address = (state.value.step as? AddServerUiState.Step.Key)?.address ?: return null
        cancelWork()
        val flow = runCatching { AuthorizationFlow(browserDoneText) }.getOrElse {
            state.update { it.copy(failure = ApiFailure.AppError("localhost")) }
            return null
        }
        authorization = flow
        state.update { it.copy(waitingForBrowser = true, failure = null) }
        job = viewModelScope.launch {
            val key = flow.use { attempt { withTimeoutOrNull(10.minutes) { it.awaitKey() } }.getOrNull() }
            state.update { it.copy(waitingForBrowser = false) }
            if (key != null) {
                onKeyReceived()
                verifyAndSave(address, key)
            }
        }
        return flow.authorizationUrl(address.url, state.value.allowControl)
    }

    fun cancelAuthorization() = cancelWork()

    fun submitKey(key: String) {
        val address = (state.value.step as? AddServerUiState.Step.Key)?.address ?: return
        if (key.isBlank()) return
        cancelWork()
        job = viewModelScope.launch { verifyAndSave(address, key.trim()) }
    }

    private fun probe(addresses: List<ServerAddress>) {
        cancelWork()
        state.update { it.copy(busy = true, failure = null) }
        job = viewModelScope.launch {
            var failure: ApiFailure? = null
            for (address in addresses) {
                failure = attempt { container.probe.check(address) }.failureOrNull()
                when (failure) {
                    null -> return@launch if (address.isEncrypted) useAddress(address)
                    else show(AddServerUiState.Step.Unencrypted(address))
                    is ApiFailure.CertificateUntrusted -> return@launch show(
                        AddServerUiState.Step.Certificate(failure.address, failure.certificate),
                    )
                    is ApiFailure.CertificateChanged -> return@launch show(
                        AddServerUiState.Step.Certificate(failure.address, failure.certificate),
                    )
                    is ApiFailure.Redirected -> return@launch show(
                        AddServerUiState.Step.Redirect(address.url, failure.target),
                    )
                    // Ohne HTTPS auf diesem Port folgt der Versuch über HTTP.
                    is ApiFailure.Unreachable, is ApiFailure.TlsFailed, is ApiFailure.Timeout -> Unit
                    else -> break
                }
            }
            state.update { it.copy(busy = false, failure = failure) }
        }
    }

    private suspend fun useAddress(address: ServerAddress) {
        val existing = container.store.data.value?.servers?.firstOrNull { it.id == extendServerId }
        when {
            existing == null -> {
                // Wer mitliest, soll möglichst wenig damit anfangen können.
                if (!address.isEncrypted) setAllowControl(false)
                show(AddServerUiState.Step.Key(address))
            }
            existing.apiKey == null -> state.update { it.copy(busy = false, failure = ApiFailure.KeyUnreadable()) }
            else -> verify(address, existing.apiKey) {
                container.store.saveServer(existing.copy(remote = address))
            }
        }
    }

    private suspend fun verifyAndSave(address: ServerAddress, key: String) = verify(address, key) { hostname ->
        // Dieselbe Adresse noch einmal einzurichten ersetzt den Schlüssel, statt den Server zu verdoppeln.
        val known = container.store.data.value?.servers?.firstOrNull { it.local.url == address.url }
        val server = known?.copy(local = address, apiKey = key)
            ?: Server(UUID.randomUUID().toString(), hostname ?: address.url.substringAfter("://"), address, apiKey = key)
        container.store.saveServer(server, activate = true)
    }

    private suspend fun verify(address: ServerAddress, key: String, save: suspend (hostname: String?) -> Unit) {
        state.update { it.copy(busy = true, failure = null) }
        val api = GraphQlUnraidApi(Server("check", "", address, apiKey = key), container.networkGeneration)
        val result = try {
            attempt { save(api.identity().hostname?.takeIf(String::isNotBlank)) }
        } finally {
            api.close()
        }
        state.update { it.copy(busy = false, failure = result.failureOrNull(), finished = result.isSuccess) }
    }

    private fun show(step: AddServerUiState.Step) = state.update { it.copy(step = step, busy = false, failure = null) }

    private fun cancelWork() {
        job?.cancel()
        authorization?.close()
        authorization = null
        state.update { it.copy(busy = false, waitingForBrowser = false) }
    }

    override fun onCleared() {
        authorization?.close()
    }
}
