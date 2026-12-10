package dev.mikkato.mdview

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

// Нативный шлюз интентов — docs/swarm/2026-12-10/arch-app.md §2.2 (полный текст спеки).
// Паттерн: cold-start кэш в configureFlutterEngine + onNewIntent + MethodChannel
// 'mdview/intents'. Никаких внешних плагинов приёма интентов.
class MainActivity : FlutterActivity() {

    // Холодный старт: intent уже здесь, а Dart-isolate ещё не поднялся —
    // кэшируем JSON; Dart заберёт через getInitialIntent и подтвердит acknowledgeIntent.
    private var pendingIntentJson: String? = null
    private var channel: MethodChannel? = null

    private companion object {
        const val CHANNEL = "mdview/intents"
        const val DEFAULT_MAX_READ_BYTES = 20L * 1024 * 1024
    }

    // Ревью fix #6: IO до 20 МБ (readUriBytes/probeUriReadable/saveToDownloads)
    // уходит с main-тредa Android на один фоновый executor; result.* возвращается
    // через Handler(Looper.getMainLooper()) — MethodChannel требует main-тред.
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    /// Выполнить [work] на ioExecutor; успех/исключение доставить в [result]
    /// на main-треде. Возврата нет — все продолжения асинхронные.
    private fun onIo(result: MethodChannel.Result, work: () -> Any?) {
        ioExecutor.execute {
            var error: Exception? = null
            var value: Any? = null
            try {
                value = work()
            } catch (e: Exception) {
                error = e
            }
            mainHandler.post {
                val e = error
                if (e != null) {
                    // сохраняем контрактный код too_large (Dart маппит в TooLarge)
                    if (e is TooLargeException) result.error("too_large", e.message, null)
                    else result.error("intent_error", e.message, null)
                } else result.success(value)
            }
        }
    }

    private class TooLargeException(limit: Long) : Exception("size>$limit")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // Cold start: вернуть закэшированный интент (null если запуск с лаунчера).
                    "getInitialIntent" -> result.success(pendingIntentJson)

                    // Dart подтвердил обработку — только теперь чистим кэш.
                    "acknowledgeIntent" -> { pendingIntentJson = null; result.success(true) }

                    // try takePersistable; false если отправитель не предложил PERSISTABLE grant.
                    "takePersistableUri" -> {
                        val uri = uriArg(call)
                        val ok = try {
                            contentResolver.takePersistableUriPermission(
                                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            true
                        } catch (_: SecurityException) { false }
                        result.success(ok)
                    }

                    // Отзываем свой persistable-grant при удалении из recent.
                    "releasePersistedUri" -> {
                        try {
                            contentResolver.releasePersistableUriPermission(
                                uriArg(call), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        } catch (_: SecurityException) { /* grant не наш — молча */ }
                        result.success(true)
                    }

                    // OpenableColumns.DISPLAY_NAME (research §3.2), fallback — lastPathSegment.
                    "resolveDisplayName" -> result.success(displayName(uriArg(call)))

                    // Побайтовое чтение в память с жёстким лимитом (для кэш-копии).
                    // Возвращает Uint8List; ошибки: "too_large", "unreadable", "intent_error".
                    // Тяжёлое IO (до 20 МБ) — на ioExecutor (ревью fix #6).
                    "readUriBytes" -> {
                        val max = call.argument<Number>("maxBytes")?.toLong()
                            ?: DEFAULT_MAX_READ_BYTES
                        val uri = uriArg(call)
                        onIo(result) { readBytes(uri, max) }
                    }

                    // Пробное чтение для пометки recent-записи live/cache-only.
                    // Открытие потока провайдера — тоже IO (ревью fix #6).
                    "probeUriReadable" -> {
                        val uri = uriArg(call)
                        onIo(result) {
                            try {
                                contentResolver.openInputStream(uri)
                                    ?.use { it.read(); true } ?: false
                            } catch (_: Exception) { false }
                        }
                    }

                    // Быстрый экспорт «В Downloads» — MediaStore Downloads,
                    // без <uses-permission> (scoped storage, API 29+; minSdk 31).
                    // Аргументы: fileName, mime, bytes(ByteArray). Возвращает
                    // итоговый DISPLAY_NAME (MediaStore сам разрешает коллизию
                    // «doc.pdf» → «doc (1).pdf»). Запись — на ioExecutor (#6).
                    "saveToDownloads" -> {
                        val name = call.argument<String>("fileName")
                            ?: error("missing 'fileName'")
                        val mime = call.argument<String>("mime")
                            ?: "application/octet-stream"
                        val bytes = call.argument<ByteArray>("bytes")
                            ?: error("missing 'bytes'")
                        onIo(result) { saveToDownloads(name, mime, bytes) }
                    }

                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("intent_error", e.message, null)
            }
        }
        channel = ch
        pendingIntentJson = describeIntent(intent)
    }

    // singleTask + новый VIEW: приходит сюда, НЕ recreated(). Без setIntent()
    // последующие recreation покажут старый intent.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val json = describeIntent(intent) ?: return
        val ch = channel
        // onNewIntent вызывается на UI-потоке — invokeMethod легален напрямую
        // (у MethodChannel нет post(); спека §2.2 предполагала TaskRunner-хелпер).
        if (ch != null) ch.invokeMethod("onIntent", json) else pendingIntentJson = json
    }

    private fun uriArg(call: MethodCall): Uri =
        Uri.parse(call.argument<String>("uri") ?: error("missing 'uri' argument"))

    // MediaStore.Downloads — scoped-storage «В Downloads» без разрешений.
    // is_pending=1 на время записи: сторонний читатель не увидит полфайла.
    // Коллизию имени MediaProvider разрешает сам («doc.pdf» → «doc (1).pdf»),
    // поэтому возвращаем фактический DISPLAY_NAME из обратной читки.
    private fun saveToDownloads(fileName: String, mime: String, bytes: ByteArray): String {
        val resolver = contentResolver
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(android.provider.MediaStore.Downloads.MIME_TYPE, mime)
            put(android.provider.MediaStore.Downloads.IS_PENDING, 1)
        }
        val collection = android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val uri = resolver.insert(collection, values)
            ?: error("MediaStore.insert returned null")
        try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: error("openOutputStream null for $uri")
            values.clear()
            values.put(android.provider.MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null) // не оставляем битую запись
            throw e
        }
        // фактический DISPLAY_NAME (MediaStore мог скорректировать при коллизии)
        resolver.query(uri,
            arrayOf(android.provider.MediaStore.Downloads.DISPLAY_NAME),
            null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(android.provider.MediaStore.Downloads.DISPLAY_NAME)
                if (idx >= 0) return c.getString(idx) ?: fileName
            }
        }
        return fileName
    }

    private fun readBytes(uri: Uri, max: Long): ByteArray =
        contentResolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0L
            var n = input.read(buf)
            while (n > 0) {
                total += n
                if (total > max) throw TooLargeException(max)
                out.write(buf, 0, n)
                n = input.read(buf)
            }
            out.toByteArray()
        } ?: throw SecurityException("openInputStream returned null for $uri")

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "content") {
            contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) return c.getString(idx)
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    // ACTION_VIEW (open-with) и ACTION_SEND (share-to). Только они; MAIN — не наш кейс.
    @Suppress("DEPRECATION") // getParcelableExtra(String, Class) требует API 33 > minSdk 31
    private fun describeIntent(i: Intent?): String? {
        if (i == null) return null
        if (i.action != Intent.ACTION_VIEW && i.action != Intent.ACTION_SEND) return null
        val uri: Uri = i.data
            ?: (i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
            ?: return null
        val type: String? = i.type ?: i.resolveType(contentResolver)
        return JSONObject()
            .put("uri", uri.toString())
            .put("mime", type ?: JSONObject.NULL)
            .put("action", i.action)
            .toString()
    }
}
