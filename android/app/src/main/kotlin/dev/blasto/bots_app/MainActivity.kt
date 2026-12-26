package dev.blasto.bots_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private var qrResult: MethodChannel.Result? = null
    private var qrCancel = "Cancel"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.blasto.bots_app/timezone")
            .setMethodCallHandler { call, result ->
                if (call.method == "identifier") result.success(TimeZone.getDefault().id)
                else result.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.blasto.shared.accounts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "read" -> result.success(BlastoAccountsStore.read(this) ?: "")
                    "write" -> {
                        val json = call.arguments as? String ?: ""
                        BlastoAccountsStore.write(this, json)
                        BlastoAccountsProvider.push(this, json)
                        result.success(null)
                    }
                    "sync" -> result.success(BlastoAccountsProvider.sync(this))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.blasto.bots_app/qr")
            .setMethodCallHandler { call, result ->
                if (call.method == "scan") {
                    qrCancel = call.argument<String>("cancel") ?: "Cancel"
                    startQrScan(result)
                } else result.notImplemented()
            }
        CarVoiceBridgeHelper.attach(this, flutterEngine)
    }

    private fun startQrScan(result: MethodChannel.Result) {
        if (qrResult != null) {
            result.success(null)
            return
        }
        qrResult = result
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 732)
            return
        }
        launchQr()
    }

    private fun launchQr() {
        startActivityForResult(
            Intent(this, BlastoQrActivity::class.java).putExtra("cancel", qrCancel),
            BlastoQrActivity.requestCode,
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CarVoiceBridgeHelper.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    fun requestMic() = requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 731)

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 731) CarVoiceBridgeHelper.permissionResult()
        if (code == 732) {
            if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) launchQr()
            else {
                qrResult?.success(null)
                qrResult = null
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != BlastoQrActivity.requestCode) return
        qrResult?.success(if (resultCode == RESULT_OK) data?.getStringExtra(BlastoQrActivity.extra) else null)
        qrResult = null
    }
}
