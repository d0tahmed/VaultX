package io.github.d0tahmed.vaultx

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * Takes one photo with the front camera, into memory only.
 *
 * Runs after a wrong PIN, if the owner turned that on. Android still shows its
 * camera indicator; there is no way around that and no attempt at one.
 */
internal class FrontCamera(private val activity: FragmentActivity) {

    private val busy = AtomicBoolean(false)

    fun shoot(done: (ByteArray?) -> Unit) {
        val granted = ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted || !busy.compareAndSet(false, true)) return done(null)
        val shot = Shot { photo ->
            busy.set(false)
            done(photo)
        }
        try {
            shot.begin()
        } catch (_: Exception) {
            shot.finish(null)
        }
    }

    private inner class Shot(private val done: (ByteArray?) -> Unit) {
        private val thread = HandlerThread("front-camera").apply { start() }
        private val handler = Handler(thread.looper)
        private val finished = AtomicBoolean(false)
        private val texture = SurfaceTexture(0).apply { setDefaultBufferSize(640, 480) }
        private val preview = Surface(texture)
        private var reader: ImageReader? = null
        private var camera: CameraDevice? = null

        fun begin() {
            val manager = activity.getSystemService(CameraManager::class.java)
            val id = manager.cameraIdList.firstOrNull {
                manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] ==
                    CameraCharacteristics.LENS_FACING_FRONT
            } ?: return finish(null)
            val traits = manager.getCameraCharacteristics(id)
            val size = traits[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]
                ?.getOutputSizes(ImageFormat.JPEG)
                ?.minByOrNull { abs(it.width * it.height - 1280 * 960) }
                ?: return finish(null)
            val orientation = traits[CameraCharacteristics.SENSOR_ORIENTATION] ?: 270

            reader = ImageReader.newInstance(size.width, size.height, ImageFormat.JPEG, 1).apply {
                setOnImageAvailableListener({ source ->
                    source.acquireLatestImage()?.use { image ->
                        val plane = image.planes[0].buffer
                        finish(ByteArray(plane.remaining()).also(plane::get))
                    }
                }, handler)
            }
            handler.postDelayed({ finish(null) }, TIMEOUT)

            if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) !=
                PackageManager.PERMISSION_GRANTED
            ) return finish(null)
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camera = device
                    attempt { startSession(device, orientation) }
                }

                override fun onDisconnected(device: CameraDevice) = finish(null)
                override fun onError(device: CameraDevice, error: Int) = finish(null)
            }, handler)
        }

        @Suppress("DEPRECATION")
        private fun startSession(device: CameraDevice, orientation: Int) {
            val target = reader!!.surface
            device.createCaptureSession(
                listOf(preview, target),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) = attempt {
                        session.setRepeatingRequest(
                            device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                                .apply { addTarget(preview) }.build(),
                            null, handler
                        )
                        // The first frames are black until exposure settles.
                        handler.postDelayed({
                            attempt {
                                val still = device.createCaptureRequest(
                                    CameraDevice.TEMPLATE_STILL_CAPTURE
                                )
                                still.addTarget(target)
                                still[CaptureRequest.JPEG_ORIENTATION] = orientation
                                still[CaptureRequest.JPEG_QUALITY] = 80
                                session.capture(still.build(), null, handler)
                            }
                        }, EXPOSURE)
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) = finish(null)
                },
                handler
            )
        }

        private fun attempt(work: () -> Unit) {
            try {
                if (!finished.get()) work()
            } catch (_: Exception) {
                finish(null)
            }
        }

        fun finish(photo: ByteArray?) {
            if (!finished.compareAndSet(false, true)) return
            runCatching { camera?.close() }
            runCatching { reader?.close() }
            preview.release()
            texture.release()
            thread.quitSafely()
            done(photo)
        }
    }

    private companion object {
        const val TIMEOUT = 5000L
        const val EXPOSURE = 600L
    }
}
