package dev.blasto.bots_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.*
import android.speech.*
import android.speech.tts.*
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

object CarVoiceBridgeHelper {
    private val main = Handler(Looper.getMainLooper())
    private var activity: MainActivity? = null
    private var channel: MethodChannel? = null
    private var recognizer: SpeechRecognizer? = null
    private var speech: TextToSpeech? = null
    private var focus: AudioFocusRequest? = null
    private var pending: MethodChannel.Result? = null
    private var language = "en-US"
    private var ready = false
    var refresh: (() -> Unit)? = null

    fun attach(host: MainActivity, engine: FlutterEngine) {
        activity = host
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.blasto.bots_app/car_voice")
        channel?.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                ready = true
                result.success("Android Auto")
                refresh?.invoke()
            } else if (call.method != "listen" && call.method != "speak") {
                result.notImplemented()
            } else if (pending != null) {
                result.error("busy", null, null)
            } else {
                pending = result
                language = if (call.argument<String>("locale") == "es") "es-ES" else "en-US"
                val listening = call.method == "listen"
                main.postDelayed({ if (pending === result) finish(null) }, if (listening) 16000L else 28000L)
                runCatching {
                    if (listening) {
                        if (granted()) listen() else host.requestMic()
                    } else speak(call.argument<String>("text").orEmpty(), result)
                }.onFailure { finish(null) }
            }
        }
    }

    fun request(method: String, command: String, callback: (Any?) -> Unit) {
        val bridge = channel
        if (!ready || bridge == null) return callback(null)
        bridge.invokeMethod(method, mapOf("source" to "androidAuto", "command" to command),
            object : MethodChannel.Result {
                override fun success(result: Any?) = callback(result)
                override fun error(code: String, message: String?, details: Any?) = callback(null)
                override fun notImplemented() = callback(null)
            })
    }

    private fun granted() = activity?.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
        PackageManager.PERMISSION_GRANTED

    fun permissionResult() {
        if (pending != null && !granted()) finish(null)
        else if (pending != null && recognizer == null && speech == null) {
            runCatching { listen() }.onFailure { finish(null) }
        }
    }

    private fun listen() {
        val host = activity ?: return finish(null)
        val current = SpeechRecognizer.createSpeechRecognizer(host)
        recognizer = current
        current.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle) {
                if (recognizer === current) finish(
                    results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                )
            }
            override fun onError(error: Int) { if (recognizer === current) finish(null) }
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        current.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language))
    }

    private fun speak(text: String, result: MethodChannel.Result) {
        val host = activity ?: return finish(null)
        val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener({ change ->
                    if (change < 0 && pending === result) finish(null)
                }, main).build()
            if (host.getSystemService(AudioManager::class.java).requestAudioFocus(request) !=
                AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return finish(null)
            focus = request
        }
        speech = TextToSpeech(host.applicationContext) { status ->
            main.post {
                if (pending !== result) return@post
                val engine = speech ?: return@post finish(null)
                if (status != TextToSpeech.SUCCESS ||
                    engine.setLanguage(Locale.forLanguageTag(language)) < 0) return@post finish(null)
                engine.setAudioAttributes(attributes)
                engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    private fun complete(value: String?) {
                        main.post { if (pending === result) finish(value) }
                    }
                    override fun onStart(id: String) {}
                    override fun onDone(id: String) = complete("")
                    @Deprecated("Required by UtteranceProgressListener")
                    override fun onError(id: String) = complete(null)
                    override fun onError(id: String, code: Int) = complete(null)
                })
                if (engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "reply") !=
                    TextToSpeech.SUCCESS) finish(null)
            }
        }
    }

    private fun finish(value: String?) {
        val result = pending ?: return
        pending = null
        recognizer?.destroy()
        recognizer = null
        speech?.shutdown()
        speech = null
        if (Build.VERSION.SDK_INT >= 26) focus?.let {
            activity?.getSystemService(AudioManager::class.java)?.abandonAudioFocusRequest(it)
        }
        focus = null
        if (value == null) result.error("audio", null, null) else result.success(value)
    }

    fun detach() {
        finish(null)
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
        ready = false
        refresh?.invoke()
    }
}
