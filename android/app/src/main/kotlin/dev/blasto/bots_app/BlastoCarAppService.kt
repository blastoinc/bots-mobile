package dev.blasto.bots_app

import android.content.Intent
import androidx.car.app.*
import androidx.car.app.model.*
import androidx.car.app.validation.HostValidator
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import java.util.Locale

class BlastoCarAppService : CarAppService() {
    override fun createHostValidator(): HostValidator = HostValidator.Builder(this)
        .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample).build()

    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen = VoiceScreen(carContext)
    }
}

private class VoiceScreen(context: CarContext) : Screen(context), DefaultLifecycleObserver {
    private var rows = emptyList<Map<*, *>>()
    private val refreshRows: () -> Unit = {
        CarVoiceBridgeHelper.request("template", "") {
            rows = (it as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()
            invalidate()
        }
    }

    init { lifecycle.addObserver(this) }

    override fun onStart(owner: LifecycleOwner) {
        CarVoiceBridgeHelper.refresh = refreshRows
        refreshRows()
    }

    override fun onStop(owner: LifecycleOwner) {
        if (CarVoiceBridgeHelper.refresh === refreshRows) CarVoiceBridgeHelper.refresh = null
    }

    override fun onGetTemplate(): Template {
        val spanish = (rows.firstOrNull()?.get("locale") ?: Locale.getDefault().language) == "es"
        val list = ItemList.Builder()
        fun action(label: String, command: String) {
            list.addItem(Row.Builder().setTitle(label).setOnClickListener {
                CarVoiceBridgeHelper.request("command", command) {
                    if (it is String) CarToast.makeText(carContext, it, CarToast.LENGTH_LONG).show()
                    refreshRows()
                }
            }.build())
        }
        if (rows.isEmpty()) {
            list.setNoItemsMessage(if (spanish) "Abra Blasto Bots al estacionar" else "Open Blasto Bots when parked")
        } else {
            action(if (spanish) "Diga un comando" else "Speak a command", "listen")
            rows.forEach { action(it["title"].toString(), it["command"].toString()) }
        }
        return ListTemplate.Builder().setTitle("Blasto Bots")
            .setHeaderAction(Action.APP_ICON).setSingleList(list.build()).build()
    }
}
