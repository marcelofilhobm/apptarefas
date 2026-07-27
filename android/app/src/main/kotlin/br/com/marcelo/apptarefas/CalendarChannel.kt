package br.com.marcelo.apptarefas

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Ponte fina para o Calendar Provider do Android.
 *
 * Esta e a rota que evita OAuth: o app Google Calendar ja mantem as agendas da
 * conta sincronizadas dentro do provider local, entao gravar aqui faz o proprio
 * Android subir o evento para a nuvem. Sem projeto no Google Cloud, sem
 * client_id, sem refresh token, sem cota de API, sem custo.
 *
 * O codigo aqui e de proposito burro: ele grava e le exatamente os millis que o
 * Dart mandou. Toda a regra de "que instante representa o dia D" mora no Dart,
 * em `lib/core/all_day_window.dart`, onde da para testar sem emulador.
 */
class CalendarChannel : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener {

    private companion object {
        const val CHANNEL = "br.com.marcelo.apptarefas/calendar"
        const val PERMISSION_REQUEST_CODE = 8021

        /** Nivel minimo de acesso que permite criar evento. Calendario de
         *  feriados fica em CAL_ACCESS_READ (200) e nao passa por aqui. */
        const val MIN_WRITABLE_ACCESS_LEVEL = CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR

        val PERMISSIONS = arrayOf(
            Manifest.permission.READ_CALENDAR,
            Manifest.permission.WRITE_CALENDAR,
        )

        /** Ordem fixa: readEvent() e isDeleted() leem o cursor por indice. */
        val EVENT_PROJECTION = arrayOf(
            CalendarContract.Events._ID,
            CalendarContract.Events.CALENDAR_ID,
            CalendarContract.Events.TITLE,
            CalendarContract.Events.DTSTART,
            CalendarContract.Events.DTEND,
            CalendarContract.Events.ALL_DAY,
            CalendarContract.Events.EVENT_TIMEZONE,
            CalendarContract.Events.DESCRIPTION,
            CalendarContract.Events.DELETED,
        )
    }

    private var channel: MethodChannel? = null
    private var context: Context? = null
    private var activity: Activity? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "hasPermissions" -> result.success(hasPermissions())
                "requestPermissions" -> requestPermissions(result)
                "listWritableCalendars" -> result.success(listWritableCalendars())
                "createEvent" -> result.success(createEvent(call))
                "updateEvent" -> result.success(updateEvent(call))
                "deleteEvent" -> result.success(deleteEvent(call))
                "getEvent" -> result.success(getEvent(call))
                "queryEvents" -> result.success(queryEvents(call))
                else -> result.notImplemented()
            }
        } catch (e: SecurityException) {
            result.error("permission_denied", e.message, null)
        } catch (e: Exception) {
            result.error("calendar_error", e.message, null)
        }
    }

    // ------------------------------------------------------------ permissoes

    // minSdk e 24, entao os metodos de permissao do proprio framework bastam e
    // nao precisamos arrastar androidx.core so por causa deles.
    private fun hasPermissions(): Boolean {
        val ctx = context ?: return false
        return PERMISSIONS.all {
            ctx.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (hasPermissions()) {
            result.success(true)
            return
        }
        val act = activity
        if (act == null) {
            result.success(false)
            return
        }
        if (pendingPermissionResult != null) {
            // Ja existe um pedido na tela; nao empilha outro.
            result.success(false)
            return
        }
        pendingPermissionResult = result
        act.requestPermissions(PERMISSIONS, PERMISSION_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    // ----------------------------------------------------------- calendarios

    /**
     * So os calendarios em que da para criar evento. O de feriados do Google e
     * somente leitura e fica de fora por causa do filtro de nivel de acesso.
     */
    private fun listWritableCalendars(): List<Map<String, Any?>> {
        val resolver = context?.contentResolver ?: return emptyList()
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_NAME,
            CalendarContract.Calendars.ACCOUNT_TYPE,
            CalendarContract.Calendars.OWNER_ACCOUNT,
            CalendarContract.Calendars.CALENDAR_COLOR,
            CalendarContract.Calendars.IS_PRIMARY,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL,
        )
        val selection = "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ? AND " +
            "${CalendarContract.Calendars.DELETED} = 0"
        val args = arrayOf(MIN_WRITABLE_ACCESS_LEVEL.toString())

        val calendars = mutableListOf<Map<String, Any?>>()
        resolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            projection,
            selection,
            args,
            "${CalendarContract.Calendars.CALENDAR_DISPLAY_NAME} ASC",
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                calendars += mapOf(
                    "id" to cursor.getLong(0).toString(),
                    "name" to (cursor.getString(1) ?: ""),
                    "accountName" to (cursor.getString(2) ?: ""),
                    "accountType" to (cursor.getString(3) ?: ""),
                    "ownerAccount" to cursor.getString(4),
                    "colorArgb" to if (cursor.isNull(5)) null else cursor.getInt(5),
                    "isPrimary" to (!cursor.isNull(6) && cursor.getInt(6) == 1),
                    "accessLevel" to cursor.getInt(7),
                )
            }
        }
        return calendars
    }

    // --------------------------------------------------------------- eventos

    /**
     * Monta os valores de um evento de dia inteiro.
     *
     * `startUtcMillis` e `endUtcMillis` chegam prontos do Dart, ja em meia-noite
     * UTC, que e o que o CalendarContract exige quando ALL_DAY = 1. O
     * EVENT_TIMEZONE vai como "UTC" pelo mesmo motivo. Nao normalizamos nada
     * aqui: se o valor chegar errado queremos que a conferencia pos-escrita no
     * Dart perceba, em vez de mascarar o problema.
     */
    private fun allDayValues(call: MethodCall): ContentValues {
        val values = ContentValues()
        values.put(CalendarContract.Events.TITLE, call.argument<String>("title"))
        values.put(CalendarContract.Events.DESCRIPTION, call.argument<String>("description") ?: "")
        values.put(CalendarContract.Events.DTSTART, call.argument<Number>("startUtcMillis")!!.toLong())
        values.put(CalendarContract.Events.DTEND, call.argument<Number>("endUtcMillis")!!.toLong())
        values.put(CalendarContract.Events.ALL_DAY, 1)
        values.put(CalendarContract.Events.EVENT_TIMEZONE, call.argument<String>("timeZone") ?: "UTC")
        return values
    }

    private fun createEvent(call: MethodCall): String {
        val resolver = context?.contentResolver ?: throw IllegalStateException("sem contexto")
        val values = allDayValues(call)
        values.put(
            CalendarContract.Events.CALENDAR_ID,
            call.argument<String>("calendarId")!!.toLong(),
        )
        val uri = resolver.insert(CalendarContract.Events.CONTENT_URI, values)
            ?: throw IllegalStateException("o provider nao devolveu uri do evento criado")
        return ContentUris.parseId(uri).toString()
    }

    private fun updateEvent(call: MethodCall): Boolean {
        val resolver = context?.contentResolver ?: return false
        val eventId = call.argument<String>("eventId")!!.toLong()
        val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId)
        return resolver.update(uri, allDayValues(call), null, null) > 0
    }

    private fun deleteEvent(call: MethodCall): Boolean {
        val resolver = context?.contentResolver ?: return false
        val eventId = call.argument<String>("eventId")!!.toLong()
        val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId)
        return resolver.delete(uri, null, null) > 0
    }

    /**
     * Le o evento cru de volta, para a conferencia pos-escrita. Devolve nulo se
     * o evento nao existe mais — que e o caso quando o usuario apagou ele pelo
     * app do Google Calendar.
     */
    private fun getEvent(call: MethodCall): Map<String, Any?>? {
        val resolver = context?.contentResolver ?: return null
        val eventId = call.argument<String>("eventId")!!.toLong()
        val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId)
        resolver.query(uri, EVENT_PROJECTION, null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return null
            // DELETED = 1 e uma exclusao ainda nao propagada pelo sync. Para o
            // app o evento ja nao existe.
            if (isDeleted(cursor)) return null
            return readEvent(cursor)
        }
        return null
    }

    /**
     * Todos os eventos de um calendario numa janela de tempo.
     *
     * Base da sincronizacao com o Claude: e assim que o app acha o envelope de
     * estado e os eventos de entrada no calendario dedicado.
     *
     * Uma excecao aqui sobe para o Dart de proposito. Consulta que falhou nao e
     * a mesma coisa que calendario vazio, e confundir as duas faria o app
     * recriar o envelope por cima de um provider que so estava indisponivel.
     */
    private fun queryEvents(call: MethodCall): List<Map<String, Any?>> {
        val resolver = context?.contentResolver ?: throw IllegalStateException("sem contexto")
        val calendarId = call.argument<String>("calendarId")!!
        val from = call.argument<Number>("fromUtcMillis")!!.toLong()
        val to = call.argument<Number>("toUtcMillis")!!.toLong()

        val selection = "${CalendarContract.Events.CALENDAR_ID} = ? AND " +
            "${CalendarContract.Events.DTSTART} >= ? AND " +
            "${CalendarContract.Events.DTSTART} < ?"
        val args = arrayOf(calendarId, from.toString(), to.toString())

        val events = mutableListOf<Map<String, Any?>>()
        resolver.query(
            CalendarContract.Events.CONTENT_URI,
            EVENT_PROJECTION,
            selection,
            args,
            "${CalendarContract.Events.DTSTART} ASC",
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                if (isDeleted(cursor)) continue
                events += readEvent(cursor)
            }
        } ?: throw IllegalStateException("o provider nao respondeu a consulta")
        return events
    }

    private fun isDeleted(cursor: android.database.Cursor): Boolean =
        !cursor.isNull(8) && cursor.getInt(8) == 1

    private fun readEvent(cursor: android.database.Cursor): Map<String, Any?> = mapOf(
        "eventId" to cursor.getLong(0).toString(),
        "calendarId" to cursor.getLong(1).toString(),
        "title" to cursor.getString(2),
        "startUtcMillis" to cursor.getLong(3),
        "endUtcMillis" to if (cursor.isNull(4)) null else cursor.getLong(4),
        "allDay" to (cursor.getInt(5) == 1),
        "timeZone" to cursor.getString(6),
        "description" to cursor.getString(7),
    )
}
