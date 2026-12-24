package io.github.qsharpy.just_print

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Receives files shared to or opened with the app and hands Dart readable local copies.
 * Also opens Android's installer for a new version that Dart has downloaded.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: Intent? = null
    private var dartReady = false
    private val io = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        // After a rotation or process restore the old share intent is delivered again; skip it.
        if (savedInstanceState == null) pending = intent
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "just_print/incoming").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "ready") {
                    dartReady = true
                    result.success(null)
                    pending?.let(::deliver)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "just_print/update").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "version" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "install" -> {
                        install(File(call.arguments as String))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                Log.w("JustPrint", "Could not ${call.method} the update", e)
                result.error("update", e.message, null)
            }
        }
    }

    /** Android asks the person first, and refuses a file that is not signed with this app's key. */
    private fun install(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                // In a task of its own, the installer stays open when Android closes this app to replace it.
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (dartReady) deliver(intent) else pending = intent
    }

    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }

    private fun deliver(intent: Intent) {
        val uris = urisOf(intent)
        if (uris.isEmpty()) return
        io.execute {
            val files = uris.mapNotNull(::copy)
            runOnUiThread {
                channel?.invokeMethod(if (files.isEmpty()) "failed" else "files", files)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun urisOf(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_VIEW -> listOfNotNull(intent.data)
        Intent.ACTION_SEND -> listOfNotNull(
            if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else intent.getParcelableExtra(Intent.EXTRA_STREAM)
        )
        Intent.ACTION_SEND_MULTIPLE -> (
            if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
        ) ?: emptyList()
        else -> emptyList()
    }

    private fun copy(uri: Uri): Map<String, String?>? = try {
        // Only content from other apps: a file:// link could point at this app's own private files.
        require(uri.scheme == "content")
        val mime = contentResolver.getType(uri) ?: ""
        var name: String? = null // Dart has a name for this in the right language.
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0)
        }
        val dir = File(cacheDir, "incoming").apply { mkdirs() }
        val target = File.createTempFile("shared", null, dir) // The prefix needs three letters or more.
        contentResolver.openInputStream(uri)!!.use { src -> target.outputStream().use { src.copyTo(it) } }
        mapOf("path" to target.path, "name" to name, "mime" to mime)
    } catch (e: Exception) {
        Log.w("JustPrint", "Could not read a shared file", e)
        null
    }
}
