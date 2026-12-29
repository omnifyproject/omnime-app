package com.omnifylabs.anime.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DownloadWakeLockRenewalTest {
    private class Clock {
        var now = 0L
        var heldUntil = 0L
        var acquisitions = 0
        var next: Pair<Runnable, Long>? = null

        val renewal = DownloadWakeLockRenewal(
            acquire = { timeout ->
                heldUntil = now + timeout
                acquisitions++
            },
            schedule = { task, delay ->
                check(next == null)
                next = task to now + delay
            },
            cancel = { task -> if (next?.first === task) next = null },
        )

        fun advanceTo(target: Long) {
            while (true) {
                val (task, at) = next ?: break
                if (at > target) break
                next = null
                now = at
                task.run()
            }
            now = target
        }
    }

    @Test
    fun longTransferKeepsTheCpuLeaseAfterInitialTimeout() {
        val clock = Clock()
        clock.renewal.start()
        clock.renewal.start()
        assertEquals(1, clock.acquisitions)
        clock.advanceTo(65L * 60L * 1000L)
        assertEquals(4, clock.acquisitions)
        assertTrue(clock.now < clock.heldUntil)
    }

    @Test
    fun stoppingDisarmsRenewalEvenIfAnOldCallbackArrives() {
        val clock = Clock()
        clock.renewal.start()
        val stale = requireNotNull(clock.next).first
        clock.renewal.stop()
        stale.run()
        clock.advanceTo(60L * 60L * 1000L)
        assertEquals(1, clock.acquisitions)
        assertEquals(null, clock.next)
    }
}
