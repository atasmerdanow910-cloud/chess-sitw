package click.sstymmarket.bazar_tm

import android.app.Application
import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import org.json.JSONObject

/**
 * Starts Firebase with the settings the app got from the Bazar TM server (lib/core/push/push_setup.dart
 * saves them). There is no google-services.json in the APK: one build works with whatever Firebase
 * project the owner sets up on the server. This runs first in every start of the app, also when
 * Android wakes it only to show a push notification.
 */
class BazarApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        try {
            if (FirebaseApp.getApps(this).isNotEmpty()) return
            val raw = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.push_config_v1", null) ?: return
            val config = JSONObject(raw)
            val options = FirebaseOptions.Builder()
                .setApiKey(config.getString("apiKey"))
                .setApplicationId(config.getString("appId"))
                .setGcmSenderId(config.getString("senderId"))
                .setProjectId(config.getString("projectId"))
                .build()
            FirebaseApp.initializeApp(this, options)
        } catch (e: Exception) {
            // No settings yet, or broken ones: the app works, push simply stays off.
        }
    }
}
