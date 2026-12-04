package com.autocrafter.remote

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object StatusBus {
    data class Snapshot(
        val monitoring: Boolean = false,
        val state: RemoteState? = null,
        val note: String = "",
        val error: String = "",
    )

    private val _snapshot = MutableStateFlow(Snapshot())
    val snapshot: StateFlow<Snapshot> = _snapshot.asStateFlow()

    fun publish(value: Snapshot) {
        _snapshot.value = value
    }
}
