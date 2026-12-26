package dev.blasto.bots_app

import android.Manifest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterActivity() {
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
                        result.success(null)
                    }
                    "sync" -> result.success(BlastoAccountsProvider.sync(this))
                    else -> result.notImplemented()
                }
            }
        CarVoiceBridgeHelper.attach(this, flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CarVoiceBridgeHelper.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    fun requestMic() = requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 731)

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 731) CarVoiceBridgeHelper.permissionResult()
    }
}
