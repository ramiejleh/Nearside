package dev.nearside

import android.Manifest
import android.content.ContentResolver
import android.content.Context
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.provider.CallLog
import android.provider.ContactsContract
import dev.nearside.link.HelperConnection
import org.json.JSONArray
import org.json.JSONObject

/**
 * Contacts and recent calls for the computer's Calls window, over either link:
 *   ← {"t":"phonebook-contacts","req"} → {"t":"phonebook-contacts","req","contacts":[…]}
 *        a contact: "name","numbers":[{"number","label"}],"starred"
 *   ← {"t":"phonebook-calls","req"}    → {"t":"phonebook-calls","req","calls":[…]}
 *        a call: "number","name"?,"date","duration" (seconds),"kind" (incoming, outgoing,
 *        missed, rejected, blocked or voicemail)
 *   → {"t":"phonebook-error","req","list":"contacts"|"calls","reason":"permission"}
 *   → {"t":"phonebook-changed"}        contacts or the call log changed
 * Needs READ_CONTACTS and READ_CALL_LOG: granted by the computer over adb with Wireless debugging,
 * asked for by the app's checklist in the simple setup. Placing a call is "call-place" (Calls).
 */
object PhoneBook {
    private const val MAX_NUMBERS = 6000
    private const val MAX_CALLS = 200

    private val worker = HandlerThread("phonebook").apply { start() }
    private val handler = Handler(worker.looper)
    @Volatile private var observing = false

    fun handle(context: Context, msg: JSONObject) {
        handler.post {
            val req = msg.opt("req")
            val type = msg.optString("t")
            val list = if (type == "phonebook-calls") "calls" else "contacts"
            val permission = if (list == "calls") Manifest.permission.READ_CALL_LOG else Manifest.permission.READ_CONTACTS
            val reply = if (context.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                JSONObject().put("t", "phonebook-error").put("req", req).put("list", list).put("reason", "permission")
            } else runCatching {
                observe(context)
                when (list) {
                    "calls" -> JSONObject().put("t", "phonebook-calls").put("req", req).put("calls", calls(context))
                    else -> JSONObject().put("t", "phonebook-contacts").put("req", req).put("contacts", contacts(context))
                }
            }.getOrElse {
                Trace.note("phonebook: can't read $list: ${it.javaClass.simpleName}")
                JSONObject().put("t", "phonebook-error").put("req", req).put("list", list).put("reason", "failed")
            }
            HelperConnection.reply(msg, reply)
        }
    }

    /** Everyone with a phone number, by name; each number once. */
    private fun contacts(context: Context): JSONArray {
        data class Contact(val name: String, val starred: Boolean, val numbers: JSONArray, val seen: HashSet<String>)
        val byId = LinkedHashMap<Long, Contact>()
        context.contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.CONTACT_ID, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME_PRIMARY,
                ContactsContract.CommonDataKinds.Phone.NUMBER, ContactsContract.CommonDataKinds.Phone.TYPE,
                ContactsContract.CommonDataKinds.Phone.LABEL, ContactsContract.CommonDataKinds.Phone.STARRED),
            null, null, "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME_PRIMARY} COLLATE LOCALIZED ASC",
        )?.use { c ->
            var rows = 0
            while (c.moveToNext() && rows++ < MAX_NUMBERS) {
                val number = c.getString(2)?.trim().orEmpty()
                if (number.isEmpty()) continue
                val name = c.getString(1)?.trim().orEmpty().ifEmpty { number }
                val contact = byId.getOrPut(c.getLong(0)) { Contact(name, c.getInt(5) == 1, JSONArray(), HashSet()) }
                // The same number saved twice (with and without the country code, from two accounts).
                val key = number.filter(Char::isDigit).takeLast(8).ifEmpty { number }
                if (!contact.seen.add(key)) continue
                val label = ContactsContract.CommonDataKinds.Phone.getTypeLabel(context.resources, c.getInt(3), c.getString(4)).toString()
                contact.numbers.put(JSONObject().put("number", number).put("label", label))
            }
        }
        return JSONArray().apply {
            byId.values.forEach { put(JSONObject().put("name", it.name).put("starred", it.starred).put("numbers", it.numbers)) }
        }
    }

    /** The newest calls, newest first. */
    private fun calls(context: Context): JSONArray {
        val args = Bundle().apply {
            putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(CallLog.Calls.DATE))
            putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
            putInt(ContentResolver.QUERY_ARG_LIMIT, MAX_CALLS)
        }
        val list = JSONArray()
        context.contentResolver.query(
            CallLog.Calls.CONTENT_URI,
            arrayOf(CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.DATE, CallLog.Calls.DURATION, CallLog.Calls.TYPE),
            args, null,
        )?.use { c ->
            while (c.moveToNext() && list.length() < MAX_CALLS) {
                val kind = when (c.getInt(4)) {
                    CallLog.Calls.INCOMING_TYPE, CallLog.Calls.ANSWERED_EXTERNALLY_TYPE -> "incoming"
                    CallLog.Calls.OUTGOING_TYPE -> "outgoing"
                    CallLog.Calls.MISSED_TYPE -> "missed"
                    CallLog.Calls.REJECTED_TYPE -> "rejected"
                    CallLog.Calls.BLOCKED_TYPE -> "blocked"
                    CallLog.Calls.VOICEMAIL_TYPE -> "voicemail"
                    else -> continue
                }
                val call = JSONObject().put("number", c.getString(0).orEmpty()).put("date", c.getLong(2))
                    .put("duration", c.getLong(3)).put("kind", kind)
                c.getString(1)?.takeIf { it.isNotBlank() }?.let { call.put("name", it) }
                list.put(call)
            }
        }
        return list
    }

    /** Tell the computers when contacts or the call log change, at most every second. */
    private fun observe(context: Context) {
        if (observing) return
        val notify = Runnable { HelperConnection.send(JSONObject().put("t", "phonebook-changed")) }
        val observer = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                if (!HelperConnection.macConnected) return // a computer reloads when it connects
                handler.removeCallbacks(notify)
                handler.postDelayed(notify, 1000)
            }
        }
        context.contentResolver.registerContentObserver(CallLog.Calls.CONTENT_URI, true, observer)
        context.contentResolver.registerContentObserver(ContactsContract.Contacts.CONTENT_URI, true, observer)
        observing = true
    }
}
