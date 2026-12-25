package com.nivorasr.app

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Handler
import android.os.Looper

/**
 * Closes the see-through screen Cashfree's SDK opens a payment app from when it stays in front.
 *
 * After the payer comes back that screen asks Cashfree about the payment before it closes. Without a
 * connection it never closes: it lies over the app unseen and takes every tap. While it is in front
 * no payment app is, so closing it stops nothing, and the app asks our own server anyway.
 */
class CashfreeScreenGuard : Application.ActivityLifecycleCallbacks {
    private val main = Handler(Looper.getMainLooper())
    private var close: Runnable? = null

    override fun onActivityResumed(activity: Activity) {
        if (activity.javaClass.name != SCREEN) return
        stop()
        close = Runnable { activity.finish() }.also { main.postDelayed(it, 5_000) }
    }

    override fun onActivityPaused(activity: Activity) {
        if (activity.javaClass.name == SCREEN) stop()
    }

    private fun stop() {
        close?.let(main::removeCallbacks)
        close = null
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {}

    private companion object {
        const val SCREEN = "com.cashfree.pg.core.api.ui.CFCoreUPIPaymentActivity"
    }
}
