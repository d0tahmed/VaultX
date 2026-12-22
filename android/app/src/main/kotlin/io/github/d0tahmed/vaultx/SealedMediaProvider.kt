package io.github.d0tahmed.vaultx

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.ProxyFileDescriptorCallback
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import java.io.FileNotFoundException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Asks the Dart side for a decrypted range. Answers null on failure. */
internal typealias RangeReader =
    (token: String, offset: Long, count: Int, done: (ByteArray?) -> Unit) -> Unit

/** Videos the player may currently read, by random token. */
internal object SealedMedia {
    class Item(val length: Long, val mimeType: String)

    private val items = ConcurrentHashMap<String, Item>()

    @Volatile
    private var reader: RangeReader? = null

    fun connect(reader: RangeReader) {
        this.reader = reader
    }

    fun disconnect() {
        reader = null
        items.clear()
    }

    fun register(context: Context, token: String, length: Long, mimeType: String): Uri {
        items[token] = Item(length, mimeType)
        return Uri.Builder().scheme("content")
            .authority("${context.packageName}.media")
            .appendPath(token)
            .build()
    }

    fun unregister(token: String) {
        items.remove(token)
    }

    fun find(uri: Uri): Pair<String, Item>? {
        val token = uri.lastPathSegment ?: return null
        return items[token]?.let { token to it }
    }

    /** Blocks the calling thread, which is never the main one. */
    fun read(token: String, offset: Long, count: Int): ByteArray? {
        if (!items.containsKey(token)) return null
        val ask = reader ?: return null
        val ready = CountDownLatch(1)
        var bytes: ByteArray? = null
        ask(token, offset, count) {
            bytes = it
            ready.countDown()
        }
        return if (ready.await(10, TimeUnit.SECONDS)) bytes else null
    }
}

/**
 * Lets the video player seek inside an encrypted file.
 *
 * The player gets an ordinary file descriptor, but every read on it is
 * answered by decrypting just that range in memory. The video is never
 * written out in the clear. The provider is not exported, and a token stops
 * working the moment the viewer closes or the vault locks.
 */
class SealedMediaProvider : ContentProvider() {

    private val worker by lazy { HandlerThread("sealed-media").apply { start() } }

    override fun onCreate() = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read only.")
        val (token, item) = SealedMedia.find(uri) ?: throw FileNotFoundException()
        val storage = context!!.getSystemService(StorageManager::class.java)
        return storage.openProxyFileDescriptor(
            ParcelFileDescriptor.MODE_READ_ONLY,
            object : ProxyFileDescriptorCallback() {
                override fun onGetSize() = item.length

                override fun onRead(offset: Long, size: Int, data: ByteArray): Int {
                    val bytes = SealedMedia.read(token, offset, size)
                        ?: throw ErrnoException("onRead", OsConstants.EIO)
                    bytes.copyInto(data)
                    return bytes.size
                }

                override fun onRelease() = Unit
            },
            Handler(worker.looper)
        )
    }

    override fun getType(uri: Uri): String? = SealedMedia.find(uri)?.second?.mimeType

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? {
        val (_, item) = SealedMedia.find(uri) ?: return null
        return MatrixCursor(arrayOf(OpenableColumns.SIZE)).apply { addRow(arrayOf(item.length)) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, where: String?, args: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<out String>?) = 0
}
