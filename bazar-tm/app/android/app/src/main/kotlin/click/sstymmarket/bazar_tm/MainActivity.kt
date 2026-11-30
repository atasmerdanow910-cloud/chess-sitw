package click.sstymmarket.bazar_tm

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "Поделиться" for a shop's link: Android's own share sheet (Imo, WhatsApp, SMS…), no extra library.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bazar/share").setMethodCallHandler { call, result ->
            if (call.method != "text") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
            }
            startActivity(Intent.createChooser(send, call.argument<String>("title")))
            result.success(true)
        }
    }
}
