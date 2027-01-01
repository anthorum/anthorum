package org.anthorum.app

import android.content.Context
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/// Closed-app sync: hosts a headless FlutterEngine running `vaultServiceMain`.
///
/// A Worker rather than the foreground service on purpose — Android 12+
/// forbids starting a foreground service from the background, so a periodic
/// FGS start would throw on modern devices. WorkManager is the sanctioned
/// path and needs no notification for runs this short. The Dart side signals
/// completion through SafBridge's `backgroundDone`; the timeout is the
/// backstop for a wedged engine.
class VaultSyncWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.Main) {
        // The visible app syncs itself; a periodic run that fires on launch
        // (overdue job) held the vault lock and failed every UI sync for ~2 min.
        // On a cold launch the job can start a moment before the activity
        // exists (A24: UI waited 7.6 s for the lock), so give it 3 s to appear.
        if (!MainActivity.alive) delay(3_000)
        if (MainActivity.foreground || MainActivity.alive) {
            return@withContext Result.success()
        }
        SafBridge.forgetListings()
        val loader = FlutterInjector.instance().flutterLoader()
        if (!loader.initialized()) loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)

        val done = CompletableDeferred<Boolean>()
        val engine = FlutterEngine(applicationContext)
        val bridge = SafBridge(
            applicationContext,
            engine.dartExecutor.binaryMessenger,
            onBackgroundDone = { success -> done.complete(success) },
        )
        val network = NetworkBridge(applicationContext, engine.dartExecutor.binaryMessenger)
        try {
            val deadline = System.currentTimeMillis() + TIMEOUT_MILLIS
            val success = withTimeout(TIMEOUT_MILLIS) {
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(
                        loader.findAppBundlePath(),
                        "package:anthorum/vault_service.dart",
                        "vaultServiceMain",
                    ),
                    listOf(deadline.toString()),
                )
                done.await()
            }
            if (success) Result.success() else Result.retry()
        } catch (_: TimeoutCancellationException) {
            Result.retry()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w("Anthorum", "Background sync failed", e)
            Result.retry()
        } finally {
            bridge.dispose()
            network.dispose()
            engine.destroy()
        }
    }

    companion object {
        // Below WorkManager's own ~10 minute execution guarantee, so a long
        // first sync retries from its checkpoint instead of being shot.
        private const val TIMEOUT_MILLIS = 9 * 60 * 1000L
    }
}

object BackgroundSync {
    private const val PERIODIC = "vault-sync-periodic"
    private const val SOON = "vault-sync-soon"

    private val network =
        Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    /// Idempotent (KEEP): called on every app start.
    fun schedulePeriodic(context: Context) {
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            PERIODIC,
            ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<VaultSyncWorker>(15, TimeUnit.MINUTES)
                .setConstraints(network)
                .build(),
        )
    }

    /// One catch-up run shortly after the app is backgrounded; the delay lets
    /// a brief app switch come back without ever spinning an engine up.
    fun runSoon(context: Context) {
        WorkManager.getInstance(context).enqueueUniqueWork(
            SOON,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<VaultSyncWorker>()
                .setInitialDelay(1, TimeUnit.MINUTES)
                .setConstraints(network)
                .build(),
        )
    }

    fun cancelSoon(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(SOON)
    }
}
