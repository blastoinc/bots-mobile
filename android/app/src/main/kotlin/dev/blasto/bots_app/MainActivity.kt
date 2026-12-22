package dev.blasto.bots_app

import android.Manifest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
