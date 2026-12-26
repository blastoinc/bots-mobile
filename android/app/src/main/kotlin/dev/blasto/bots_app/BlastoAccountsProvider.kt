package dev.blasto.bots_app

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.UriMatcher
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject

/** Signature-protected store other Blasto apps can read and merge. */
class BlastoAccountsProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val json = context?.let { BlastoAccountsStore.read(it) } ?: ""
        return MatrixCursor(arrayOf("json")).apply { addRow(arrayOf(json)) }
    }

    override fun getType(uri: Uri): String = "vnd.android.cursor.item/vnd.dev.blasto.accounts"

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        write(values)
        return uri
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int {
        write(values)
        return 1
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
        context?.let { BlastoAccountsStore.write(it, """{"activeAccountId":"","accounts":[]}""") }
        return 1
    }

    private fun write(values: ContentValues?) {
        val json = values?.getAsString("json") ?: return
        context?.let { BlastoAccountsStore.write(it, json) }
    }

    companion object {
        const val PATH = "blasto_accounts_v1"
        val matcher = UriMatcher(UriMatcher.NO_MATCH).apply {
            addURI("*", PATH, 1)
        }

        val peerAuthorities = listOf(
            "dev.blasto.bots_app.blasto_accounts",
            "dev.blasto.vibe_app.blasto_accounts",
            "dev.blasto.pulse_mobile.blasto_accounts",
            "dev.blasto.command.center.blasto_accounts",
            "dev.blasto.bots_mobile.blasto_accounts",
            "dev.blasto.vibe_mobile.blasto_accounts",
            "dev.blasto.command_center_mobile.blasto_accounts",
        )

        fun push(context: Context, json: String) {
            val self = "${context.packageName}.blasto_accounts"
            for (authority in peerAuthorities) {
                if (authority == self) continue
                pushPeer(context, authority, json)
            }
        }

        fun sync(context: Context): String {
            var merged = parse(BlastoAccountsStore.read(context))
            val self = "${context.packageName}.blasto_accounts"
            for (authority in peerAuthorities) {
                if (authority == self) continue
                val peer = queryPeer(context, authority) ?: continue
                merged = merge(merged, peer)
            }
            val encoded = merged.toString()
            BlastoAccountsStore.write(context, encoded)
            for (authority in peerAuthorities) {
                if (authority == self) continue
                pushPeer(context, authority, encoded)
            }
            return encoded
        }

        private fun queryPeer(context: Context, authority: String): JSONObject? {
            return try {
                context.contentResolver.query(
                    Uri.parse("content://$authority/$PATH"),
                    arrayOf("json"),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (!cursor.moveToFirst()) return null
                    parse(cursor.getString(0))
                }
            } catch (_: Exception) {
                null
            }
        }

        private fun pushPeer(context: Context, authority: String, json: String) {
            try {
                val values = ContentValues().apply { put("json", json) }
                context.contentResolver.insert(Uri.parse("content://$authority/$PATH"), values)
            } catch (_: Exception) {
                // The peer may be missing, locked, or signed with another key.
            }
        }

        private fun parse(raw: String?): JSONObject {
            return try {
                if (raw.isNullOrBlank()) empty() else JSONObject(raw)
            } catch (_: Exception) {
                empty()
            }
        }

        private fun empty() = JSONObject()
            .put("activeAccountId", "")
            .put("accounts", JSONArray())

        private fun merge(local: JSONObject, peer: JSONObject): JSONObject {
            val byId = linkedMapOf<String, JSONObject>()
            fun take(source: JSONObject) {
                val accounts = source.optJSONArray("accounts") ?: return
                for (i in 0 until accounts.length()) {
                    val account = accounts.optJSONObject(i) ?: continue
                    val id = account.optString("id")
                    if (id.isEmpty()) continue
                    val current = byId[id]
                    if (current == null ||
                        account.optString("addedAt") >= current.optString("addedAt")
                    ) {
                        byId[id] = account
                    }
                }
            }
            take(local)
            take(peer)
            val accounts = JSONArray()
            byId.values.forEach { accounts.put(it) }
            val active = local.optString("activeAccountId").ifEmpty {
                peer.optString("activeAccountId")
            }
            return JSONObject()
                .put("activeAccountId", active)
                .put("accounts", accounts)
        }
    }
}
