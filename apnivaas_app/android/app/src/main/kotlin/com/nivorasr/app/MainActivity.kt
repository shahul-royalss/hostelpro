package com.nivorasr.app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.model.UpdateAvailability
import java.io.ByteArrayOutputStream
import java.util.Locale
import kotlin.concurrent.thread

// A FragmentActivity because local_auth's BiometricPrompt needs one (round 3 app lock).
class MainActivity : FlutterFragmentActivity() {
    private var restoreAuthenticatorIme = false
    private val truecaller = TruecallerSignIn(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apnivaas/authenticator-ime")
            .setMethodCallHandler { call, result ->
                if (call.method != "showWhenWindowFocused") result.notImplemented()
                else {
                    restoreAuthenticatorIme = true
                    showAuthenticatorIme()
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apnivaas/truecaller")
            .setMethodCallHandler { call, result ->
                if (call.method == "authorize") truecaller.authorize(result) else result.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apnivaas/payu")
            .setMethodCallHandler { call, result ->
                if (call.method != "openUpi") result.notImplemented()
                else result.success(openPayuUpi((call.arguments as? Map<*, *>)?.get("uri") as? String))
            }
        // Free rent: the payment apps on this phone, and opening the one the tenant picked.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apnivaas/upi")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "apps" -> thread {
                        val apps = upiApps()
                        runOnUiThread { result.success(apps) }
                    }
                    "open" -> result.success(openUpiApp(call.argument<String>("package"), call.argument<String>("link")))
                    else -> result.notImplemented()
                }
            }
        // Round 6: the Play Store and Google Maps, as apps. "openStore" opens this app's own
        // listing in the Play Store app and "openMap" a geo: pin in a maps app. Neither builds an
        // https link, so neither can ever land in a browser.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apnivaas/apps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkUpdate" -> checkUpdate(result)
                    "openStore" -> result.success(openStore())
                    "openMap" -> result.success(
                        openMap(call.argument<Double>("lat"), call.argument<Double>("lng"), call.argument<String>("label"))
                    )
                    else -> result.notImplemented()
                }
            }
    }

    /** Asks Google Play whether a newer build of this app is published. Never throws to Dart. */
    private fun checkUpdate(result: MethodChannel.Result) {
        var answered = false
        fun answer(value: Map<String, Any?>) {
            if (answered) return
            answered = true
            result.success(value)
        }
        try {
            AppUpdateManagerFactory.create(this).appUpdateInfo
                .addOnSuccessListener { info ->
                    val available = info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE ||
                        info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                    answer(mapOf("available" to available, "versionCode" to info.availableVersionCode()))
                }
                // A build not installed from Play (a sideloaded APK) lands here: nothing to say.
                .addOnFailureListener { answer(mapOf("available" to false)) }
        } catch (e: Exception) {
            answer(mapOf("available" to false))
        }
    }

    private fun openStore(): Boolean {
        val listing = Uri.parse("market://details?id=$packageName")
        for (pkg in listOf("com.android.vending", null)) {
            val view = Intent(Intent.ACTION_VIEW, listing).apply {
                if (pkg != null) setPackage(pkg)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (view.resolveActivity(packageManager) == null) continue
            try {
                startActivity(view)
                return true
            } catch (e: ActivityNotFoundException) {
                // Try the next one.
            }
        }
        return false
    }

    private fun openMap(lat: Double?, lng: Double?, label: String?): Boolean {
        if (lat == null || lng == null || lat !in -90.0..90.0 || lng !in -180.0..180.0) return false
        val at = String.format(Locale.ROOT, "%.6f,%.6f", lat, lng)
        val name = (label ?: "").replace(Regex("[()\n\r]"), " ").take(80).trim()
        val pin = Uri.parse("geo:$at?q=" + Uri.encode(if (name.isEmpty()) at else "$at($name)"))
        for (pkg in listOf("com.google.android.apps.maps", null)) {
            val view = Intent(Intent.ACTION_VIEW, pin).apply { if (pkg != null) setPackage(pkg) }
            if (view.resolveActivity(packageManager) == null) continue
            try {
                startActivity(view)
                return true
            } catch (e: ActivityNotFoundException) {
                // Try the next one.
            }
        }
        return false
    }

    /** The apps that answer `upi://pay`, with their own names and icons. The list never leaves the phone. */
    private fun upiApps(): List<Map<String, Any>> = try {
        val pay = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay"))
        // Not filtered by ActivityInfo.enabled: that is only what the other app's manifest says. Payment
        // apps switch their UPI screen on after registration, so the check hid every real one. The query
        // leaves out what is switched off.
        @Suppress("DEPRECATION")
        val ready = packageManager.queryIntentActivities(pay, PackageManager.MATCH_DEFAULT_ONLY)
            .map { it.activityInfo }.filter { it.exported }.map { it.packageName }
        // One that does not take UPI links yet can still be opened to pay a UPI ID.
        val known = listOf("com.phonepe.app", "com.google.android.apps.nbu.paisa.user", "net.one97.paytm", "in.org.npci.upiapp")
            .filter { packageManager.getLaunchIntentForPackage(it) != null }
        (ready + known).distinct().filter { it != packageName }
            .mapNotNull { pkg ->
                try {
                    val info = packageManager.getApplicationInfo(pkg, 0)
                    val picture = Bitmap.createBitmap(144, 144, Bitmap.Config.ARGB_8888)
                    info.loadIcon(packageManager).apply { setBounds(0, 0, 144, 144) }.draw(Canvas(picture))
                    val icon = ByteArrayOutputStream()
                    picture.compress(Bitmap.CompressFormat.PNG, 100, icon)
                    mapOf(
                        "package" to pkg,
                        "name" to info.loadLabel(packageManager).toString(),
                        "icon" to icon.toByteArray(),
                    )
                } catch (_: Exception) {
                    null
                }
            }
    } catch (_: RuntimeException) {
        emptyList()
    }

    /** With a [link] the app opens on that payment, without one on its own first screen. */
    private fun openUpiApp(pkg: String?, link: String?): Boolean {
        if (pkg.isNullOrBlank()) return false
        val view = when {
            link == null -> packageManager.getLaunchIntentForPackage(pkg)
            link.startsWith("upi://pay?") -> Intent(Intent.ACTION_VIEW, Uri.parse(link)).setPackage(pkg)
            else -> null
        } ?: return false
        return try {
            startActivity(view)
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    // The hosted checkout supplies the payment details. A successful launch says
    // nothing about payment status, which must be verified on the server.
    private fun openPayuUpi(raw: String?): Boolean {
        if (raw.isNullOrBlank() || raw.length > 8192 || raw.any { it.isISOControl() }) return false
        var target: String? = null
        val link = when {
            raw.startsWith("upi://pay?") -> raw
            raw.startsWith("intent://pay?") && raw.endsWith(";end") -> {
                // Extract only the UPI scheme and target package. Never launch a
                // supplied Android Intent, component, flag, extra or fallback URL.
                val marker = "#Intent;"
                if (!raw.contains(marker)) return false
                val attributes = raw.substringAfter(marker).removeSuffix(";end").split(';')
                if (attributes.filter { it.startsWith("scheme=") }.singleOrNull() != "scheme=upi") return false
                val pkg = attributes.filter { it.startsWith("package=") }.singleOrNull()
                    ?.removePrefix("package=") ?: return false
                if (pkg.length > 255 || !pkg.matches(Regex("[a-zA-Z][a-zA-Z0-9_]*(?:[.][a-zA-Z][a-zA-Z0-9_]*)+"))) return false
                target = pkg
                "upi:" + raw.substringBefore(marker).removePrefix("intent:")
            }
            else -> return false
        }
        return try {
            val uri = Uri.parse(link)
            if (uri.encodedAuthority != "pay" || !uri.encodedPath.isNullOrEmpty() || uri.fragment != null ||
                uri.getQueryParameters("pa").singleOrNull().isNullOrBlank()) return false
            val view = Intent(Intent.ACTION_VIEW, uri).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                if (target != null) setPackage(target)
            }
            @Suppress("DEPRECATION")
            val handlers = packageManager.queryIntentActivities(view, PackageManager.MATCH_DEFAULT_ONLY)
            // As in upiApps(): no look at ActivityInfo.enabled.
            if (handlers.none { it.activityInfo.exported && it.activityInfo.packageName != packageName &&
                    (target == null || it.activityInfo.packageName == target) }) return false
            startActivity(if (target == null) Intent.createChooser(view, "Pay with") else view)
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun showAuthenticatorIme() {
        val view = currentFocus ?: window.decorView
        if (!restoreAuthenticatorIme || !view.hasWindowFocus()) return
        restoreAuthenticatorIme = false
        androidx.core.view.WindowCompat.getInsetsController(window, view)
            .show(androidx.core.view.WindowInsetsCompat.Type.ime())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) showAuthenticatorIme()
    }

    override fun onStop() {
        restoreAuthenticatorIme = false
        super.onStop()
    }

    override fun onDestroy() {
        truecaller.cancel()
        super.onDestroy()
    }
}
