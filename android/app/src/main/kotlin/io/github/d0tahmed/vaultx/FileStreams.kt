package io.github.d0tahmed.vaultx

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.util.Size
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import kotlin.math.max

/**
 * Moves files across the channel piece by piece.
 *
 * Picked photos go straight from the gallery into the encryptor and exports
 * straight out of it. No readable copy touches this app's storage.
 */
internal class FileStreams(private val resolver: ContentResolver) {

    private val open = HashMap<Int, Closeable>()
    private var next = 1
    private val buffer = ByteArray(PIECE)

    fun openForReading(uri: Uri): Int =
        keep(resolver.openInputStream(uri) ?: throw IOException("Cannot read that file."))

    fun openForWriting(uri: Uri): Int =
        keep(resolver.openOutputStream(uri, "wt") ?: throw IOException("Cannot write there."))

    /** Returns null at the end of the stream. */
    fun read(handle: Int): ByteArray? {
        val stream = open[handle] as? InputStream ?: throw IOException("Stream is closed.")
        val count = stream.read(buffer)
        return if (count < 0) null else buffer.copyOf(count)
    }

    fun write(handle: Int, bytes: ByteArray) {
        val stream = open[handle] as? OutputStream ?: throw IOException("Stream is closed.")
        stream.write(bytes)
    }

    fun close(handle: Int) {
        open.remove(handle)?.close()
    }

    fun closeAll() {
        open.values.forEach { runCatching(it::close) }
        open.clear()
        buffer.fill(0)
    }

    private fun keep(stream: Closeable): Int = next++.also { open[it] = stream }

    // -------------------------------------------------------------- thumbnails

    fun describe(context: Context, uri: Uri): Map<String, Any?> {
        val mime = resolver.getType(uri) ?: "application/octet-stream"
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        var duration: Int? = null
        val thumbnail = runCatching {
            if (mime.startsWith("video/")) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(context, uri)
                    duration = retriever
                        .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull()
                    retriever.frameAtTime?.let(::shrink)
                } finally {
                    retriever.release()
                }
            } else {
                decode(uri)
            }
        }.getOrNull()
        return mapOf(
            "uri" to uri.toString(),
            "name" to name,
            "mime" to mime,
            "thumbnail" to thumbnail?.let(::toJpeg),
            "duration" to duration
        )
    }

    private fun decode(uri: Uri): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(resolver, uri)
            return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                val scaled = fit(info.size.width, info.size.height)
                decoder.setTargetSize(scaled.width, scaled.height)
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val options = BitmapFactory.Options().apply {
            inSampleSize = max(1, max(bounds.outWidth, bounds.outHeight) / THUMBNAIL)
        }
        return resolver.openInputStream(uri)
            ?.use { BitmapFactory.decodeStream(it, null, options) }
            ?.let(::shrink)
    }

    private fun shrink(bitmap: Bitmap): Bitmap {
        val size = fit(bitmap.width, bitmap.height)
        return Bitmap.createScaledBitmap(bitmap, size.width, size.height, true)
    }

    private fun fit(width: Int, height: Int): Size {
        val scale = minOf(1f, THUMBNAIL.toFloat() / max(width, height))
        return Size(max(1, (width * scale).toInt()), max(1, (height * scale).toInt()))
    }

    private fun toJpeg(bitmap: Bitmap): ByteArray = ByteArrayOutputStream().use {
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, it)
        bitmap.recycle()
        it.toByteArray()
    }

    private companion object {
        const val PIECE = 256 * 1024
        const val THUMBNAIL = 480
    }
}
