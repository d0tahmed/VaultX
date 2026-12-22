package io.github.d0tahmed.vaultx

import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.provider.Settings
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.concurrent.Executors

/** The one channel between the Dart app and Android. Mirrors `device.dart`. */
internal class DeviceChannel(
    private val activity: FragmentActivity,
    messenger: BinaryMessenger,
    private val requests: ActivityRequests
) : MethodChannel.MethodCallHandler {

    private val context: Context = activity.applicationContext
    private val channel = MethodChannel(messenger, "vaultx/device")
    private val main = Handler(Looper.getMainLooper())

    // Keystore calls take tens of milliseconds and must not block a frame.
    // One thread keeps them in order; files get their own so that a long
    // import never delays an unlock.
    private val keystoreThread = Executors.newSingleThreadExecutor()
    private val fileThread = Executors.newSingleThreadExecutor()

    private val attemptKeys by lazy { AttemptKeys(context) }
    private val biometricKey = BiometricKey(activity)
    private val streams = FileStreams(context.contentResolver)
    private val camera = FrontCamera(activity)

    init {
        channel.setMethodCallHandler(this)
        SealedMedia.connect { token, offset, count, done ->
            main.post {
                channel.invokeMethod(
                    "media.read",
                    mapOf("token" to token, "offset" to offset, "count" to count),
                    object : MethodChannel.Result {
                        override fun success(result: Any?) = done(result as? ByteArray)
                        override fun error(code: String, message: String?, details: Any?) = done(null)
                        override fun notImplemented() = done(null)
                    }
                )
            }
        }
    }

    fun notifyScreenOff() = channel.invokeMethod("screenOff", null)

    fun close() {
        channel.setMethodCallHandler(null)
        SealedMedia.disconnect()
        streams.closeAll()
        keystoreThread.shutdown()
        fileThread.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "system.paths" -> result.success(
                mapOf(
                    // Never part of any backup, whatever the manifest says.
                    "vault" to File(context.noBackupFilesDir, "vault").path,
                    "legacy" to context.getDir("flutter", Context.MODE_PRIVATE).path
                )
            )
            "system.hardware" -> result.success(hardware())
            "system.hazards" -> background(fileThread, result) { Hazards.find(context) }
            "system.clock" -> result.success(
                mapOf(
                    "boot" to Settings.Global.getInt(
                        context.contentResolver, Settings.Global.BOOT_COUNT, 0
                    ),
                    "elapsed" to SystemClock.elapsedRealtime()
                )
            )
            "system.openUrl" -> openUrl(call.argument("url")!!, result)
            "system.purgeLegacy" -> background(keystoreThread, result) { purgeLegacy() }

            "clipboard.copy" -> {
                copy(call.argument("text")!!, call.argument<Number>("clearAfter")!!.toLong())
                result.success(null)
            }

            "gate.strength" -> background(keystoreThread, result) { attemptKeys.strength }
            "gate.provision" -> background(keystoreThread, result) {
                attemptKeys.provision(call.argument("alias")!!, call.argument("key")!!)
            }
            "gate.spend" -> background(keystoreThread, result) {
                attemptKeys.spend(
                    call.argument("alias")!!,
                    call.argument("message")!!,
                    call.argument("rounds")!!
                )
            }
            "gate.destroy" -> background(keystoreThread, result) {
                attemptKeys.destroy(call.argument("alias")!!)
            }
            "gate.aliases" -> background(keystoreThread, result) { attemptKeys.aliases() }

            "biometric.ready" -> result.success(biometricKey.ready)
            "biometric.enrol" -> biometricKey.enrol { settle(it, result) }
            "biometric.unlock" -> biometricKey.unlock(
                call.argument("wrapped")!!, call.argument("iv")!!
            ) { settle(it, result) }
            "biometric.forget" -> background(keystoreThread, result) { biometricKey.forget() }

            "media.pick" -> requests.pickMedia { uris ->
                background(fileThread, result) { uris.map { streams.describe(context, it) } }
            }
            "media.register" -> result.success(
                SealedMedia.register(
                    context,
                    call.argument("token")!!,
                    call.argument<Number>("length")!!.toLong(),
                    call.argument("mime")!!
                ).toString()
            )
            "media.unregister" -> {
                SealedMedia.unregister(call.argument("token")!!)
                result.success(null)
            }

            "file.open" -> requests.openFile { result.success(it?.toString()) }
            "file.create" -> requests.createFile(
                call.argument("name")!!, call.argument("mime")!!
            ) { result.success(it?.toString()) }

            "stream.open" -> background(fileThread, result) {
                streams.openForReading(Uri.parse(call.argument("uri")!!))
            }
            "stream.create" -> background(fileThread, result) {
                streams.openForWriting(Uri.parse(call.argument("uri")!!))
            }
            "stream.read" -> background(fileThread, result) {
                streams.read(call.argument("handle")!!)
            }
            "stream.write" -> background(fileThread, result) {
                streams.write(call.argument("handle")!!, call.argument("bytes")!!)
            }
            "stream.close" -> background(fileThread, result) {
                call.argument<Int>("handle")?.let(streams::close)
            }

            "camera.request" -> requests.requestCamera(result::success)
            "camera.shoot" -> camera.shoot { photo -> main.post { result.success(photo) } }

            else -> result.notImplemented()
        }
    }

    private fun background(
        executor: java.util.concurrent.Executor,
        result: MethodChannel.Result,
        work: () -> Any?
    ) = executor.execute {
        val outcome = runCatching(work)
        main.post { settle(outcome, result) }
    }

    private fun settle(outcome: Result<Any?>, result: MethodChannel.Result) = outcome.fold(
        onSuccess = { result.success(if (it is Unit) null else it) },
        onFailure = {
            when (it) {
                is AttemptKeys.Spent -> result.error("spent", null, null)
                is BiometricKey.Failure -> result.error(it.code, it.message, null)
                else -> result.error("failed", it.message ?: it.javaClass.simpleName, null)
            }
        }
    )

    private fun hardware(): Map<String, Any> {
        val manager = context.getSystemService(ActivityManager::class.java)
        val memory = ActivityManager.MemoryInfo().also(manager::getMemoryInfo)
        return mapOf(
            "totalMemory" to memory.totalMem,
            "lowEnd" to manager.isLowRamDevice,
            "sdk" to Build.VERSION.SDK_INT
        )
    }

    private fun openUrl(url: String, result: MethodChannel.Result) {
        val uri = Uri.parse(url)
        val opened = uri.scheme in setOf("https", "http") && runCatching {
            activity.startActivity(
                Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
            )
        }.isSuccess
        if (opened) result.success(null) else result.error("failed", "No browser found.", null)
    }

    // --------------------------------------------------------------- clipboard

    private val clipboard = context.getSystemService(ClipboardManager::class.java)
    private val clearClipboard = Runnable {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                clipboard.clearPrimaryClip()
            } else {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
            }
        }
    }

    private fun copy(text: String, clearAfter: Long) {
        val clip = ClipData.newPlainText("", text)
        // Hides the text in the clipboard preview and from keyboard suggestions.
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        clipboard.setPrimaryClip(clip)
        main.removeCallbacks(clearClipboard)
        main.postDelayed(clearClipboard, clearAfter)
    }

    /** VaultX 3 kept the PIN itself here. */
    private fun purgeLegacy() {
        for (name in listOf("FlutterSecureStorage", "FlutterSecureKeyStorage")) {
            context.deleteSharedPreferences(name)
        }
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.aliases().toList()
            .filter { it.contains("FlutterSecureStorage") }
            .forEach(store::deleteEntry)
    }
}
