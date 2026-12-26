package dev.blasto.bots_app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.*
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.widget.Button
import android.widget.FrameLayout
import com.google.zxing.BinaryBitmap
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer

class BlastoQrActivity : Activity(), TextureView.SurfaceTextureListener {
    private lateinit var preview: TextureView
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private val decoder = MultiFormatReader()
    @Volatile private var done = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            finish()
            return
        }
        preview = TextureView(this)
        preview.surfaceTextureListener = this
        val cancel = Button(this).apply {
            text = intent.getStringExtra("cancel") ?: "Cancel"
            setOnClickListener { finish() }
        }
        setContentView(
            FrameLayout(this).apply {
                addView(preview, FrameLayout.LayoutParams(-1, -1))
                addView(
                    cancel,
                    FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.START).apply {
                        topMargin = 48
                        leftMargin = 24
                    },
                )
            },
        )
    }

    override fun onSurfaceTextureAvailable(surface: android.graphics.SurfaceTexture, width: Int, height: Int) {
        openCamera()
    }

    override fun onSurfaceTextureSizeChanged(surface: android.graphics.SurfaceTexture, width: Int, height: Int) {}
    override fun onSurfaceTextureDestroyed(surface: android.graphics.SurfaceTexture): Boolean {
        closeCamera()
        return true
    }
    override fun onSurfaceTextureUpdated(surface: android.graphics.SurfaceTexture) {}

    @SuppressLint("MissingPermission")
    private fun openCamera() {
        val manager = getSystemService(CAMERA_SERVICE) as CameraManager
        val id = manager.cameraIdList.firstOrNull { cameraId ->
            manager.getCameraCharacteristics(cameraId)
                .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
        } ?: manager.cameraIdList.firstOrNull() ?: return finish()
        thread = HandlerThread("blasto-qr").also { it.start() }
        handler = Handler(thread!!.looper)
        reader = ImageReader.newInstance(1280, 720, ImageFormat.YUV_420_888, 2).apply {
            setOnImageAvailableListener({ source ->
                val image = source.acquireLatestImage() ?: return@setOnImageAvailableListener
                try {
                    if (done) return@setOnImageAvailableListener
                    val plane = image.planes[0]
                    val bytes = ByteArray(plane.buffer.remaining())
                    plane.buffer.get(bytes)
                    val luminance = PlanarYUVLuminanceSource(
                        bytes,
                        plane.rowStride,
                        image.height,
                        0,
                        0,
                        image.width.coerceAtMost(plane.rowStride),
                        image.height,
                        false,
                    )
                    val text = decoder.decodeWithState(BinaryBitmap(HybridBinarizer(luminance))).text
                    if (!text.isNullOrBlank()) {
                        done = true
                        setResult(RESULT_OK, Intent().putExtra(extra, text))
                        runOnUiThread { finish() }
                    }
                } catch (_: Exception) {
                    decoder.reset()
                } finally {
                    image.close()
                }
            }, handler)
        }
        manager.openCamera(
            id,
            object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camera = device
                    startPreview(device)
                }
                override fun onDisconnected(device: CameraDevice) {
                    device.close()
                    finish()
                }
                override fun onError(device: CameraDevice, error: Int) {
                    device.close()
                    finish()
                }
            },
            handler,
        )
    }

    private fun startPreview(device: CameraDevice) {
        val texture = preview.surfaceTexture ?: return
        texture.setDefaultBufferSize(1280, 720)
        val previewSurface = Surface(texture)
        val readerSurface = reader?.surface ?: return
        device.createCaptureSession(
            listOf(previewSurface, readerSurface),
            object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(capture: CameraCaptureSession) {
                    session = capture
                    val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        addTarget(previewSurface)
                        addTarget(readerSurface)
                    }
                    capture.setRepeatingRequest(request.build(), null, handler)
                }
                override fun onConfigureFailed(session: CameraCaptureSession) {
                    finish()
                }
            },
            handler,
        )
    }

    private fun closeCamera() {
        session?.close()
        camera?.close()
        reader?.close()
        thread?.quitSafely()
        session = null
        camera = null
        reader = null
        thread = null
        handler = null
    }

    override fun onDestroy() {
        closeCamera()
        super.onDestroy()
    }

    companion object {
        const val extra = "qr"
        const val requestCode = 733
    }
}
