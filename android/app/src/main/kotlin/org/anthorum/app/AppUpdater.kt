package org.anthorum.app

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/// Installs a release APK that `lib/android_updater.dart` downloaded and
/// checked against its published SHA-256.
///
/// Android never lets a sideloaded app replace itself silently: the session
/// below ends in the system's own "Install" prompt (and, the first time, its
/// "allow installs from Anthorum" switch). Before that, [check] refuses an APK
/// that is not this package or is signed by another key, so a substituted
/// download stops here rather than at the system's signature error.
class AppUpdater(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    companion object {
        const val STATUS_ACTION = "org.anthorum.app.INSTALL_STATUS"
    }

    private val channel = MethodChannel(messenger, "org.anthorum.app/updater")
    private val worker = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "packageName" -> result.success(activity.packageName)
                "check" -> {
                    val path = call.argument<String>("path")
                    if (path == null) result.error("args", "path missing", null)
                    else worker.execute { reply(result) { check(path) } }
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) result.error("args", "path missing", null)
                    else worker.execute { reply(result) { install(path); true } }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun reply(result: MethodChannel.Result, work: () -> Any?) {
        try {
            val value = work()
            activity.runOnUiThread { result.success(value) }
        } catch (e: Exception) {
            activity.runOnUiThread { result.error("updater", e.message, null) }
        }
    }

    /// Package, version code and whether the APK's signer equals this app's.
    private fun check(path: String): Map<String, Any?> {
        val pm = activity.packageManager
        val archive = pm.getPackageArchiveInfo(path, signatureFlags())
            ?: throw IllegalStateException("Not a readable APK")
        val installed = pm.getPackageInfo(activity.packageName, signatureFlags())
        val theirs = signers(archive)
        val ours = signers(installed)
        return mapOf(
            "package" to archive.packageName,
            "versionCode" to versionCode(archive),
            "installedVersionCode" to versionCode(installed),
            "sameSigner" to (theirs.isNotEmpty() && theirs == ours),
        )
    }

    @Suppress("DEPRECATION")
    private fun signatureFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES

    /// SHA-256 of each signing certificate (current signers only).
    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signing = info.signingInfo ?: return emptySet()
            if (signing.hasMultipleSigners()) signing.apkContentsSigners
            else signing.signingCertificateHistory?.takeLast(1)?.toTypedArray()
        } else {
            info.signatures
        } ?: return emptySet()
        val sha = MessageDigest.getInstance("SHA-256")
        return signatures.map { sig ->
            sha.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }.toSet()
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode
        else info.versionCode.toLong()

    /// Streams the APK into a PackageInstaller session and commits it. The
    /// result comes back to [MainActivity] as [STATUS_ACTION]; see [onStatus].
    private fun install(path: String) {
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(activity.packageName)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val file = File(path)
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            file.inputStream().use { input ->
                session.openWrite("tylog.apk", 0, file.length()).use { out ->
                    input.copyTo(out)
                    session.fsync(out)
                }
            }
            val intent = Intent(activity, MainActivity::class.java)
                .setAction(STATUS_ACTION)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
            val pending = PendingIntent.getActivity(activity, sessionId, intent, flags)
            session.commit(pending.intentSender)
        }
    }

    /// Handles the installer's status intent: shows the system prompt, or tells
    /// Dart why the install stopped. Returns false for any other intent.
    fun onStatus(intent: Intent?): Boolean {
        if (intent?.action != STATUS_ACTION) return false
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm != null) activity.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS -> Unit // the app is replaced and restarted
            else -> channel.invokeMethod(
                "installFailed",
                mapOf(
                    "status" to status,
                    "message" to intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE),
                ),
            )
        }
        return true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }
}
