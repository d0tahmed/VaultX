package io.github.d0tahmed.vaultx

import android.Manifest
import android.net.Uri
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity

/** The system screens VaultX opens, each answering a single waiting caller. */
internal class ActivityRequests(activity: FragmentActivity) {

    private var onMedia: ((List<Uri>) -> Unit)? = null
    private var onFile: ((Uri?) -> Unit)? = null
    private var onCamera: ((Boolean) -> Unit)? = null
    private var createType = "application/octet-stream"

    private val media = activity.registerForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(MAX_ITEMS)
    ) { uris -> onMedia.also { onMedia = null }?.invoke(uris) }

    private val open = activity.registerForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri -> onFile.also { onFile = null }?.invoke(uri) }

    private val create = activity.registerForActivityResult(
        object : ActivityResultContracts.CreateDocument("*/*") {
            override fun createIntent(context: android.content.Context, input: String) =
                super.createIntent(context, input).setType(createType)
        }
    ) { uri -> onFile.also { onFile = null }?.invoke(uri) }

    private val camera = activity.registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted -> onCamera.also { onCamera = null }?.invoke(granted) }

    fun pickMedia(done: (List<Uri>) -> Unit) {
        onMedia?.invoke(emptyList())
        onMedia = done
        launch(media, PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) {
            onMedia = null
            done(emptyList())
        }
    }

    fun openFile(done: (Uri?) -> Unit) {
        onFile?.invoke(null)
        onFile = done
        launch(open, arrayOf("*/*")) {
            onFile = null
            done(null)
        }
    }

    fun createFile(name: String, mimeType: String, done: (Uri?) -> Unit) {
        onFile?.invoke(null)
        onFile = done
        createType = mimeType
        launch(create, name) {
            onFile = null
            done(null)
        }
    }

    fun requestCamera(done: (Boolean) -> Unit) {
        onCamera?.invoke(false)
        onCamera = done
        camera.launch(Manifest.permission.CAMERA)
    }

    /** Some stripped-down systems ship without a file picker. */
    private fun <T> launch(launcher: ActivityResultLauncher<T>, input: T, missing: () -> Unit) {
        try {
            launcher.launch(input)
        } catch (_: android.content.ActivityNotFoundException) {
            missing()
        }
    }

    private companion object {
        const val MAX_ITEMS = 50
    }
}
