package com.omnifylabs.anime.app

internal class DownloadWakeLockRenewal(
    private val acquire: (Long) -> Unit,
    private val schedule: (Runnable, Long) -> Unit,
    private val cancel: (Runnable) -> Unit,
) : Runnable {
    private var active = false

    fun start() {
        if (active) return
        active = true
        run()
    }

    fun stop() {
        active = false
        cancel(this)
    }

    override fun run() {
        if (!active) return
        acquire(30L * 60L * 1000L)
        schedule(this, 20L * 60L * 1000L)
    }
}
