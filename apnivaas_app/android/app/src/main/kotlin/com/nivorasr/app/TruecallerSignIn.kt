package com.nivorasr.app

import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import com.truecaller.android.sdk.oAuth.CodeVerifierUtil
import com.truecaller.android.sdk.oAuth.TcOAuthCallback
import com.truecaller.android.sdk.oAuth.TcOAuthData
import com.truecaller.android.sdk.oAuth.TcOAuthError
import com.truecaller.android.sdk.oAuth.TcSdk
import com.truecaller.android.sdk.oAuth.TcSdkOptions
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** One Flutter reply per consent request, including cancellation and a missing SDK callback. */
internal class TruecallerSignIn(private val activity: FragmentActivity) {
    private val main = Handler(Looper.getMainLooper())
    private var pending: Request? = null

    fun authorize(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "Truecaller is already open.", null)
            return
        }
        val request = Request(result)
        pending = request
        try {
            request.start()
        } catch (_: RuntimeException) {
            request.finish("failed")
        }
    }

    fun cancel() { pending?.finish("cancelled") }

    private inner class Request(val reply: MethodChannel.Result) : TcOAuthCallback {
        private val state = UUID.randomUUID().toString()
        private val verifier = CodeVerifierUtil.generateRandomCodeVerifier()
        private val timeout = Runnable { finish("timeout") }
        private var launcher: ActivityResultLauncher<Intent>? = null

        fun start() {
            val options = TcSdkOptions.Builder(activity, this)
                .sdkOptions(TcSdkOptions.OPTION_VERIFY_ONLY_TC_USERS)
                .consentHeadingOption(TcSdkOptions.SDK_CONSENT_HEADING_CONTINUE_WITH)
                .footerType(TcSdkOptions.FOOTER_TYPE_ANOTHER_METHOD)
                .ctaText(TcSdkOptions.CTA_TEXT_CONTINUE)
                .build()
            TcSdk.init(options)
            val sdk = TcSdk.getInstance()
            if (!sdk.isOAuthFlowUsable) return finish("needs_app")
            val challenge = CodeVerifierUtil.getCodeChallenge(verifier) ?: return finish("failed")
            sdk.setOAuthState(state)
            sdk.setOAuthScopes(arrayOf("profile", "phone", "openid"))
            sdk.setCodeChallenge(challenge)
            val target = activity.activityResultRegistry.register(
                "apnivaas-truecaller-$state", ActivityResultContracts.StartActivityForResult()
            ) { result ->
                if (pending === this) {
                    try {
                        if (!sdk.onActivityResultObtained(activity, result.resultCode, result.data)) {
                            finish(if (result.resultCode == android.app.Activity.RESULT_CANCELED) "cancelled" else "failed")
                        }
                    } catch (_: RuntimeException) {
                        finish("failed")
                    }
                }
            }
            launcher = target
            main.postDelayed(timeout, 60_000)
            sdk.getAuthorizationCode(activity, target)
        }

        override fun onSuccess(tcOAuthData: TcOAuthData) {
            if (tcOAuthData.state == state && tcOAuthData.authorizationCode.isNotBlank()) {
                finish("authorized", tcOAuthData.authorizationCode)
            } else finish("failed")
        }

        override fun onFailure(tcOAuthError: TcOAuthError) {
            android.util.Log.i("ApnivaasTruecaller", "Consent returned SDK error " + tcOAuthError.errorCode)
            finish(when (tcOAuthError.errorCode) {
                2, 13, 14 -> "cancelled"
                5, 10, 11 -> "needs_app"
                12 -> "invalid_partner"
                16 -> "unsupported"
                else -> "failed"
            })
        }

        override fun onVerificationRequired(tcOAuthError: TcOAuthError?) = finish("needs_app")

        fun finish(status: String, code: String? = null) {
            activity.runOnUiThread {
                if (pending !== this) return@runOnUiThread
                pending = null
                main.removeCallbacks(timeout)
                android.util.Log.i("ApnivaasTruecaller", "Consent outcome: " + status)
                runCatching { launcher?.unregister() }
                runCatching { TcSdk.clear() }
                reply.success(if (code == null) mapOf("status" to status) else
                    mapOf("status" to status, "code" to code, "verifier" to verifier))
            }
        }
    }
}
