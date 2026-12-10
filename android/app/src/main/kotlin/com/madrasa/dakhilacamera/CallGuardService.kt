package com.madrasa.dakhilacamera

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * P৫ (ধাপ ৫) — **ব্যাকগ্রাউন্ড কল-গার্ড**: অ্যাপ পেছনে থাকলে/স্ক্রিন অফ হলেও
 * ws সকেট Doze-এ মরে যায় না, আর ইনকামিং কল লক-স্ক্রিনে ফুটে ওঠে।
 *
 * কেন প্রয়োজন (ম্যাপা ফিল্ড-ডেটা): দুই ফোনের টেস্টে স্ক্রিন-অফের পর `sockets`
 * ২→০ পড়ত (রিয়েলটাইম সার্ভারের `/health`-এ দেখা গেছে), ফলে রিং কখনো
 * পৌঁছাত না। এই LAN-সংস্করণে FCM/push নেই — তাই একমাত্র পথই হলো
 * **প্রসেসকে নিজে বাঁচিয়ে রাখা**।
 *
 * ⚠️ সীমা, স্পষ্ট করে: ব্যবহারকারী অ্যাপ recents- থেকে **সোয়াইপ করে মেরে
 * দিলে** কিছুই চলবে না (কোনো push-gateway নেই)। service-টা "ব্যাকগ্রাউন্ডে
 * চলছে" অবস্থাকে বাঁচায়, "মরে গেছে" অবস্থাকে নয়।
 *
 * মোড দুই (`mode`):
 *  * `call` — কল রিং/চলমান; `foregroundServiceType=phoneCall` (Android 14-এ
 *    আলাদা পারমিশন লাগে) + রিংটোন-চ্যানেলে full-screen-intent নোটিফিকেশন
 *  * `keepalive` — টগল-অন অবস্থায় চ্যাট-সেশন বাঁচিয়ে রাখার ongoing
 *    নোটিফিকেশন (`specialUse`; অফিসের ফোনে স্থায়ী ব্যাজ দেখাতে চাই না,
 *    তাই ডিফল্ট বন্ধ — Dart-এর সেটিংস টগল)
 */
class CallGuardService : Service() {

    companion object {
        private const val TAG = "JamiatussunnahApps"

        const val ACTION_START = "com.madrasa.dakhilacamera.guard.START"
        const val ACTION_STOP = "com.madrasa.dakhilacamera.guard.STOP"
        const val EXTRA_MODE = "mode"

        /** একটাই নোটিফিকেশন-আইডি — মোড বদলালে পুরোনোটা সরে নতুনটি বসে। */
        const val NOTIF_ID = 4401

        private const val CH_KEEPALIVE = "jamiatussunnah_apps_keepalive"
        private const val CH_CALL = "jamiatussunnah_apps_call"

        /**
         * চলতি কলের শব্দহীন ongoing ব্যাজ। **আলাদা চ্যানেল কেন:** আগে
         * foreground service-ও `CH_CALL` (রিংটোন-সুর) ব্যবহার করত — রিসিভের
         * পর ইন-কল ব্যাজ বসানো মাত্র ফোন আবার রিং বাজাত। এই চ্যানেল IMPORTANCE_LOW
         * ও শব্দহীন, তাই রিসিভের পর নীরব; আসল ইনকামিং-নোটিফিকেশন (`ringNotify`)
         * আগের মতোই `CH_CALL`-এ থাকে।
         */
        private const val CH_CALL_ONGOING = "jamiatussunnah_apps_call_ongoing"

        @Volatile
        var running: Boolean = false
            private set

        @Volatile
        var mode: String = ""
            private set

        /** Dart (`lib/utils/call_guard.dart`) থেকে কল; ব্যর্থ হলে নীরবে false। */
        fun start(ctx: Context, m: String) {
            val i = Intent(ctx, CallGuardService::class.java).setAction(ACTION_START)
                .putExtra(EXTRA_MODE, m)
            try {
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (e: Exception) {
                // Android 12+ ব্যাকগ্রাউন্ড-থেকে FGS শুরু ব্লক করতে পারে —
                // কল/চ্যাট তবু চলবে, শুধু বাঁচিয়ে-রাখার গ্যারান্টি কমবে
                Log.w(TAG, "guard start failed: ${e.message}")
            }
        }

        fun stop(ctx: Context) {
            try {
                ctx.startService(Intent(ctx, CallGuardService::class.java)
                    .setAction(ACTION_STOP))
            } catch (e: Exception) {
                Log.w(TAG, "guard stop failed: ${e.message}")
            }
        }

        /** foreground-service-এর চ্যানেল: কল চলাকালেও শব্দহীন। */
        fun channelOf(m: String): String = if (m == "call") CH_CALL_ONGOING else CH_KEEPALIVE

        /** আসল ইনকামিং-কল নোটিফিকেশনের রিংটোন-চ্যানেল (`ringNotify`)। */
        fun ringChannel(): String = CH_CALL
    }

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                running = false
                mode = ""
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                val m = intent?.getStringExtra(EXTRA_MODE) ?: "keepalive"
                mode = m
                val n = buildNotification(m)
                // Android 14 (API 34): type-সহ startForeground না-করলে
                // SecurityException। phoneCall = API 29+; specialUse = API 34+
                // (পুরোনো API-তে সেই ধ্রুবক সিস্টেম চেনে না → ০ = টাইপবিহীন)
                val type = when (m) {
                    "call" -> if (Build.VERSION.SDK_INT >= 29)
                        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL else 0
                    else -> if (Build.VERSION.SDK_INT >= 34)
                        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
                }
                try {
                    ServiceCompat.startForeground(this, NOTIF_ID, n, type)
                    running = true
                } catch (e: Exception) {
                    Log.w(TAG, "startForeground($m) ব্যর্থ: ${e.message}")
                    try {
                        startForeground(NOTIF_ID, n)   // পুরনো API/পারমিশন-বহির্ভূত পথ
                        running = true
                    } catch (e2: Exception) {
                        Log.w(TAG, "startForeground fallback-ও ব্যর্থ: ${e2.message}")
                        stopSelf()
                        return START_NOT_STICKY
                    }
                }
            }
        }
        return START_STICKY
    }

    /** মোড-বদল (keepalive ↔ call) হলে নোটিফিকেশনও বদলায়। */
    private fun buildNotification(m: String): android.app.Notification {
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pi = if (open != null)
            PendingIntent.getActivity(this, 0, open, flags) else null

        val inCall = m == "call"
        val b = NotificationCompat.Builder(this, channelOf(m))
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(if (inCall) "কল চলছে" else "চ্যাট ব্যাকগ্রাউন্ডে চালু")
            .setContentText(if (inCall)
                "রিল্যাক্স করে কথা বলুন — স্ক্রিন অফ করলেও কল ভাঙবে না"
            else
                "নতুন বার্তা ও কল ধরার জন্য চলছে — সেটিংস থেকে বন্ধ করা যায়")
            .setOngoing(true)
            .setContentIntent(pi)
            .setOnlyAlertOnce(true)
        if (inCall) {
            b.setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // লক-স্ক্রিনে রিং UI — full-screen intent (ব্যবহারকারী না-চালু করলে
            // সিস্টেম শুধু হেড-আপ দেখায়; Dart সেটি চেক করে ব্যাখ্যা দেখাবে)
            if (pi != null) b.setFullScreenIntent(pi, true)
        } else {
            b.setPriority(NotificationCompat.PRIORITY_LOW)
        }
        return b.build()
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (nm.getNotificationChannel(CH_KEEPALIVE) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CH_KEEPALIVE, "ব্যাকগ্রাউন্ড কিপ-অ্যালাইভ",
                NotificationManager.IMPORTANCE_LOW   // শব্দহীন ongoing ব্যাজ
            ).apply { description = "চ্যাট সংযোগ বাঁচিয়ে রাখার নোটিফিকেশন" })
        }
        if (nm.getNotificationChannel(CH_CALL) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CH_CALL, "ইনকামিং কল", NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "ইনকামিং কলের রিংটোন ও লক-স্ক্রিন UI"
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 400, 250, 400, 250, 400)
                setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE), null)
            })
        }
        if (nm.getNotificationChannel(CH_CALL_ONGOING) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CH_CALL_ONGOING, "চলতি কল", NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "কল চলাকালীন নীরব ongoing ব্যাজ — কোনো রিংটোন নয়"
                enableVibration(false)
                setSound(null, null)
            })
        }
    }

    override fun onDestroy() {
        running = false
        mode = ""
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /** MainActivity-র চ্যানেল হ্যান্ডলারের জন্য ছোট-স্ট্যাটাস। */
    fun statusMap(): Map<String, Any?> = mapOf(
        "running" to running,
        "mode" to mode,
        "type_supported" to (Build.VERSION.SDK_INT >= 29),
        "sdk" to Build.VERSION.SDK_INT,
    )
}
