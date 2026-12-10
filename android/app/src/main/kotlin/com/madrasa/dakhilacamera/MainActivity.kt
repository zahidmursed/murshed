package com.madrasa.dakhilacamera

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.content.Intent
import android.content.ComponentName
import android.content.pm.PackageManager
import android.provider.Settings
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {

    /// Dart side: lib/utils/gallery_saver.dart
    private val channelName = "jamiatussunnah_apps/gallery"
    private val albumName = "DakhilaCamera"

    /// #৮২ ইনকামিং কলের রিংটোন (অ্যাপ সামনে থাকলেও বাজে — নোটিফিকেশন-চ্যানেলের
    /// শব্দ তখন বাজে না, তাই দ্বৈত হয় না)। `ringtone`/`ringHandler` শুধু এই
    /// অবস্থার জন্য; `ringStop` বা Activity-মৃত্যুতে দুটোই পরিষ্কার হয়।
    private var ringtone: Ringtone? = null
    private var ringHandler: Handler? = null
    private var galleryReadResult: MethodChannel.Result? = null
    private var folderStageResult: MethodChannel.Result? = null

    /// P৪ অডিও কলের মাইক পারমিশন (Dart: lib/utils/permission_helper.dart)
    private var micPermResult: MethodChannel.Result? = null
    private var micPendingRationale = false

    /// P৬ ভিডিও কলের ক্যামেরা পারমিশন
    private var camPermResult: MethodChannel.Result? = null
    private var camPendingRationale = false

    /// বার্তার লাইভ অ্যালার্ট (Dart: lib/utils/alert_helper.dart) — নেটিভ
    /// হেড-আপ নোটিফিকেশন: শব্দ + ভাইব্রেশন, নতুন প্লাগিন ছাড়াই
    private var notifPermResult: MethodChannel.Result? = null
    private var notifPendingRationale = false

    companion object {
        /// Keystore-এ থাকা AES-256/GCM কীর alias। কী কখনো অ্যাপের বাইরে
        /// আসে না — তাই root করা ফোনেও SharedPreferences-এর সাইফারটেক্সট পড়া যায় না।
        private const val KEY_ALIAS = "dakhila_secure_prefs"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORM = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
        private const val TAG = "JamiatussunnahApps"
        /// বার্তার হেড-আপ নোটিফিকেশনের চ্যানেল (importance HIGH = শব্দসহ)
        private const val CHAT_CHANNEL = "jamiatussunnah_apps_messages"
        /// নোটিশ-বোর্ডের চ্যানেল — importance HIGH (হেড-আপ), কিন্তু **শব্দহীন**;
        /// «টং» + ভাইব্রেশন আলাদা `noticeAlert` করে, তাই দ্বৈত শব্দ হয় না।
        private const val CH_NOTICE = "jamiatussunnah_apps_notices"
    }

    /// Keystore থেকে AES কী নেয় (না থাকলে তৈরি করে)।
    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (ks.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let {
            return it.secretKey
        }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        gen.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                // ব্যাকআপে কী যাবে না — অন্য ফোনে একই prefs দিয়ে ডিকোড হবে না
                .setUserAuthenticationRequired(false)
                .build()
        )
        return gen.generateKey()
    }

    /// স্ট্রিং → base64(iv ‖ ciphertext)। doFinal একবারই কল হয় (GCM-এ
    /// প্রতিবার কল করলে ভিন্ন ciphertext পাওয়া যায়)।
    private fun encryptSecret(plain: String): String {
        val c = Cipher.getInstance(TRANSFORM)
        c.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = c.iv
        val ct = c.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(iv + ct, Base64.NO_WRAP)
    }

    /// base64(iv ‖ ciphertext) → স্ট্রিং। অথেনটিকেশন ট্যাগ মিললে মাত্রই।
    private fun decryptSecret(payload: String): String {
        val raw = Base64.decode(payload, Base64.NO_WRAP)
        val c = Cipher.getInstance(TRANSFORM)
        c.init(
            Cipher.DECRYPT_MODE, secretKey(),
            GCMParameterSpec(GCM_TAG_BITS, raw, 0, 12)
        )
        return String(c.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8)
    }

    /**
     * ফোনের মডেল-ও সিস্টেম-তথ্য (সিঙ্ক-লগ দেখানোর জন্য)।
     *
     * গুরুত্বপূর্ণ: কোনো ব্যক্তিগত শনাক্তকারী আইডি (IMEI, ফোন-নম্বর,
     * অ্যাপ-সাইনেচার, MAC, লোকেশন) এখানে নেই — শুধু যে তথ্য যেকোনো ফোনেই
     * সেটিংস-এ দেখা যায়। ফলে এটি ব্যক্তিগত শনাক্ত করে না।
     */
    private fun deviceInfoMap(): Map<String, Any> {
        val pkg = packageManager.getPackageInfo(packageName, 0)
        val ver = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkg.versionName ?: ""
        } else {
            @Suppress("DEPRECATION") pkg.versionName ?: ""
        }
        return mapOf(
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "brand"       to (Build.BRAND ?: ""),
            "model"       to (Build.MODEL ?: ""),
            "device"      to (Build.DEVICE ?: ""),
            "android"     to Build.VERSION.RELEASE,
            "sdk"         to Build.VERSION.SDK_INT,
            "app"         to ver,
            "appBuild"    to (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                                  pkg.longVersionCode else
                                  @Suppress("DEPRECATION") pkg.versionCode.toLong()).toString(),
            "abi"         to (Build.SUPPORTED_ABIS.firstOrNull() ?: "")
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceInfo" -> result.success(deviceInfoMap())
                    "saveToGallery" -> {
                        val path = call.argument<String>("path")
                        val fileName = call.argument<String>("fileName")
                        if (path == null || fileName == null) {
                            result.error("INVALID_ARGS", "path and fileName required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(saveToGallery(path, fileName))
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message, null)
                        }
                    }
                    "deleteFromGallery" -> {
                        val fileName = call.argument<String>("fileName")
                        if (fileName == null) {
                            result.error("INVALID_ARGS", "fileName required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(deleteFromGallery(fileName))
                        } catch (e: Exception) {
                            result.error("DELETE_FAILED", e.message, null)
                        }
                    }
                    "shareFile" -> {
                        val path = call.argument<String>("path")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (path == null) {
                            result.error("INVALID_ARGS", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(shareFile(path, mime))
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message, null)
                        }
                    }
                    "copyGalleryPhoto" -> {
                        val fileName = call.argument<String>("fileName")
                        val destPath = call.argument<String>("destPath")
                        if (fileName == null || destPath == null) {
                            result.error("INVALID_ARGS", "fileName and destPath required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(copyGalleryPhoto(fileName, destPath))
                        } catch (e: Exception) {
                            result.error("COPY_FAILED", e.message, null)
                        }
                    }
                    "listGalleryPhotos" -> {
                        // পুরনো ছবি রিকভারি: গ্যালারিতে এই অ্যালবামের ফাইলনামগুলো
                        if (hasImageReadPermission()) {
                            result.success(galleryFileNames())
                        } else {
                            // runtime permission চাই — ফলাফল onRequestPermissionsResult-এ
                            galleryReadResult = result
                            requestImageReadPermission()
                        }
                    }
                    "viewFile" -> {
                        val path = call.argument<String>("path")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (path == null) {
                            result.error("INVALID_ARGS", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(viewFile(path, mime))
                        } catch (e: Exception) {
                            result.error("VIEW_FAILED", e.message, null)
                        }
                    }
                    "getAppVersion" -> {
                        try {
                            val pInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pInfo.versionCode.toLong()
                            }
                            result.success(mapOf(
                                "versionName" to (pInfo.versionName ?: ""),
                                "versionCode" to vCode
                            ))
                        } catch (e: Exception) {
                            result.error("VERSION_FAILED", e.message, null)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("INVALID_ARGS", "path required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(installApk(path))
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message, null)
                        }
                    }
                    "secureStore" -> {
                        val value = call.argument<String>("value")
                        if (value == null) {
                            result.error("INVALID_ARGS", "value required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(encryptSecret(value))
                        } catch (e: Exception) {
                            result.error("SECURE_STORE_FAILED", e.message, null)
                        }
                    }
                    "secureRead" -> {
                        val payload = call.argument<String>("value")
                        if (payload == null) {
                            result.error("INVALID_ARGS", "value required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(decryptSecret(payload))
                        } catch (e: Exception) {
                            // কী বদলে গেছে/ভাঙা (যেমন অ্যাপ ডেটা মুছে ফেলা) — শুধু null
                            Log.w("SecureRead", "decrypt failed: ${e.message}")
                            result.success(null)
                        }
                    }
                    "shareText" -> {
                        val text = call.argument<String>("text") ?: ""
                        try {
                            result.success(shareText(text))
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message, null)
                        }
                    }
                    "pickAndStageFolder" -> {
                        // ইউজার SAF ট্রি-পিকারে ফোল্ডার বাছবে; ফলাফল
                        // onActivityResult(3001)-এ এসে ব্যাকগ্রাউন্ডে স্টেজিং হবে।
                        folderStageResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                        startActivityForResult(intent, 3001)
                    }
                    // ---- P৪/P৬: মাইক ও ক্যামেরা পারমিশন (নেটিভ) ----
                    "hasMicPermission" -> result.success(
                        ActivityCompat.checkSelfPermission(this, "android.permission.RECORD_AUDIO") ==
                                PackageManager.PERMISSION_GRANTED
                    )
                    "requestMicPermission" -> {
                        if (ActivityCompat.checkSelfPermission(this, "android.permission.RECORD_AUDIO") ==
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success("granted")
                        } else {
                            val showRationale = ActivityCompat.shouldShowRequestPermissionRationale(
                                this, "android.permission.RECORD_AUDIO"
                            )
                            micPermResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf("android.permission.RECORD_AUDIO"),
                                2002
                            )
                            micPendingRationale = showRationale
                        }
                    }
                    "hasCameraPermission" -> result.success(
                        ActivityCompat.checkSelfPermission(this, "android.permission.CAMERA") ==
                                PackageManager.PERMISSION_GRANTED
                    )
                    "requestCameraPermission" -> {
                        if (ActivityCompat.checkSelfPermission(this, "android.permission.CAMERA") ==
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success("granted")
                        } else {
                            val showRationale = ActivityCompat.shouldShowRequestPermissionRationale(
                                this, "android.permission.CAMERA"
                            )
                            camPermResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf("android.permission.CAMERA"),
                                2004
                            )
                            camPendingRationale = showRationale
                        }
                    }
                    "openAppSettings" -> {
                        try {
                            val intent = Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            intent.data = Uri.parse("package:$packageName")
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_FAILED", e.message, null)
                        }
                    }
                    // ---- বার্তার লাইভ অ্যালার্ট (নেটিভ, প্লাগিন ছাড়া) ----
                    "notifPermission" -> result.success(notifAllowed())
                    "requestNotifPermission" -> {
                        // Android 13 (API 33)-এর আগে নোটিফিকেশন রানটাইম-পারমিশন চায় না
                        if (Build.VERSION.SDK_INT < 33 || notifAllowed()) {
                            result.success("granted")
                        } else {
                            val showRationale = ActivityCompat.shouldShowRequestPermissionRationale(
                                this, "android.permission.POST_NOTIFICATIONS"
                            )
                            notifPermResult = result
                            notifPendingRationale = showRationale
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf("android.permission.POST_NOTIFICATIONS"),
                                2003
                            )
                        }
                    }
                    "notifyMessage" -> {
                        val id = (call.argument<String>("id") ?: call.argument<Any>("id").toString())
                        val title = call.argument<String>("title") ?: "নতুন বার্তা"
                        val body = call.argument<String>("body") ?: ""
                        val notice = call.argument<Boolean>("notice") == true
                        result.success(postMessageNotif(id, title, body, notice))
                    }
                    "noticeAlert" -> {
                        val ms = ((call.argument<Any>("ms") as? Number)?.toInt() ?: 320)
                            .coerceIn(120, 800)
                        vibrateFor(260)
                        playNoticeTone(ms)
                        result.success(true)
                    }
                    "vibrate" -> {
                        val ms = (call.argument<Any>("ms") as? Number)?.toInt() ?: 250
                        vibrateFor(ms)
                        result.success(true)
                    }

                    // ---- P৫ ব্যাকগ্রাউন্ড কল-গার্ড (নেটিভ, প্লাগিন ছাড়া) ----
                    "guardStart" -> {
                        val m = call.argument<String>("mode") ?: "keepalive"
                        CallGuardService.start(applicationContext, m)
                        result.success(CallGuardService.running)
                    }
                    "guardStop" -> {
                        CallGuardService.stop(applicationContext)
                        result.success(false)
                    }
                    "guardStatus" -> {
                        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                        val fsi = if (Build.VERSION.SDK_INT >= 34)
                            nm.canUseFullScreenIntent() else true
                        result.success(mapOf(
                            "running" to CallGuardService.running,
                            "mode" to CallGuardService.mode,
                            "notificationsEnabled" to nm.areNotificationsEnabled(),
                            // Android 14+: ফুল-স্ক্রিন ইন্টেন্ট ব্যবহারকারীর অনুমতি
                            // ছাড়াই না-ও চলতে পারে → তখন লক-স্ক্রিন UI হবে না,
                            // শুধু হেড-আপ; Dart সেটি দেখে ব্যাখ্যা দেখাবে
                            "fullScreenAllowed" to fsi,
                            "batteryIgnoring" to isBatteryIgnoring(),
                            "rom" to romName(),
                        ))
                    }
                    "ringNotify" -> {
                        val title = call.argument<String>("title") ?: "ইনকামিং কল"
                        val body = call.argument<String>("body") ?: ""
                        val id = (call.argument<Any>("callId") ?: "call").toString()
                        result.success(postIncomingCallNotif(id, title, body))
                    }
                    "ringCancel" -> {
                        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                        nm.cancel(CallGuardService.NOTIF_ID + 1)
                        stopRingtone()
                        result.success(true)
                    }
                    "ringStart" -> result.success(startRingtone())
                    "ringStop" -> {
                        stopRingtone()
                        result.success(true)
                    }
                    "requestIgnoreBattery" -> {
                        // সিস্টেম-ডায়ালগ ("এই অ্যাপকে অপ্টিমাইজেশন থেকে বাদ দিন") —
                        // Doze সকেট মেরে ফেলার একমাত্র বৈধ প্রতিরোধ
                        result.success(requestIgnoreBattery())
                    }
                    "openAutostartSettings" -> {
                        // হুয়াওয়ে/মিউআই অটো-স্টার্ট পাতা; না-খুললে অ্যাপ-ইনফো
                        result.success(openAutostartSettings())
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 2002) {
            val granted =
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            micPermResult?.let { pending ->
                val status = when {
                    granted -> "granted"
                    micPendingRationale -> "denied"
                    else -> "permanentlyDenied"
                }
                pending.success(status)
            }
            micPermResult = null
            micPendingRationale = false
            return
        }
        if (requestCode == 2003) {
            // POST_NOTIFICATIONS (Android 13+) — বার্তার শব্দ/ভাইব্রেশন এখানেই নির্ভর
            val granted =
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            notifPermResult?.let { pending ->
                pending.success(
                    when {
                        granted -> "granted"
                        notifPendingRationale -> "denied"
                        else -> "permanentlyDenied"
                    }
                )
            }
            notifPermResult = null
            notifPendingRationale = false
            return
        }
        if (requestCode == 2004) {
            // P৬ ক্যামেরা পারমিশন (ভিডিও কল)
            val granted =
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            camPermResult?.let { pending ->
                pending.success(
                    when {
                        granted -> "granted"
                        camPendingRationale -> "denied"
                        else -> "permanentlyDenied"
                    }
                )
            }
            camPermResult = null
            camPendingRationale = false
            return
        }
        if (requestCode == 2001) {
            val granted =
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            galleryReadResult?.let { pending ->
                if (granted) pending.success(galleryFileNames())
                else pending.error("PERMISSION_DENIED", "Storage permission denied", null)
            }
            galleryReadResult = null
        }
    }

    private fun hasImageReadPermission(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            checkSelfPermission(android.Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }

    private fun requestImageReadPermission() {
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            android.Manifest.permission.READ_MEDIA_IMAGES
        } else {
            android.Manifest.permission.READ_EXTERNAL_STORAGE
        }
        ActivityCompat.requestPermissions(this, arrayOf(permission), 2001)
    }

    /// Pictures/DakhilaCamera-তে থাকা ফাইলের নামগুলো (রিকভারির জন্য)।
    private fun galleryFileNames(): List<String> {
        val resolver = applicationContext.contentResolver
        val projection = arrayOf(MediaStore.Images.Media.DISPLAY_NAME)
        val selection: String
        val selectionArgs: Array<String>
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            selection = "${MediaStore.Images.Media.RELATIVE_PATH}=?"
            selectionArgs = arrayOf(relativePath())
        } else {
            selection = "${MediaStore.Images.Media.DATA} LIKE ?"
            selectionArgs = arrayOf("%${relativePath()}%")
        }
        val names = mutableListOf<String>()
        resolver.query(imageCollection(), projection, selection, selectionArgs, null)
            ?.use { cursor ->
                val idx = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
                while (cursor.moveToNext()) names.add(cursor.getString(idx))
            }
        return names
    }

    /// গ্যালারির কপি থেকে অ্যাপ ডিরেক্টরিতে ফাইল ফেরত আনে (রিকভারি)।
    private fun copyGalleryPhoto(fileName: String, destPath: String): Boolean {
        val resolver = applicationContext.contentResolver
        val selection: String
        val selectionArgs: Array<String>
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            selection =
                "${MediaStore.Images.Media.RELATIVE_PATH}=? AND ${MediaStore.Images.Media.DISPLAY_NAME}=?"
            selectionArgs = arrayOf(relativePath(), fileName)
        } else {
            selection =
                "${MediaStore.Images.Media.DATA} LIKE ? AND ${MediaStore.Images.Media.DISPLAY_NAME}=?"
            selectionArgs = arrayOf("%${relativePath()}%", fileName)
        }
        resolver.query(
            imageCollection(),
            arrayOf(MediaStore.Images.Media._ID),
            selection,
            selectionArgs,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val id = cursor.getLong(0)
                val uri = android.content.ContentUris.withAppendedId(imageCollection(), id)
                resolver.openInputStream(uri)?.use { input ->
                    val dest = File(destPath)
                    dest.parentFile?.mkdirs()
                    dest.outputStream().use { output -> input.copyTo(output) }
                    return true
                }
            }
        }
        return false
    }

    private fun imageCollection(): Uri =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }

    private fun relativePath(): String = "Pictures/$albumName"

    /// ছবিটি গ্যালারিতে (Pictures/DakhilaCamera) সেভ করে।
    /// একই নামের আগের এন্ট্রি আগে মুছে ফেলে — retake-এ ডুপ্লিকেট হয় না।
    private fun saveToGallery(srcPath: String, fileName: String): String? {
        val resolver = applicationContext.contentResolver
        deleteFromGallery(fileName)

        val mime = if (fileName.lowercase().endsWith(".png")) "image/png" else "image/jpeg"
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, relativePath())
                put(MediaStore.Images.Media.IS_PENDING, 1)
            } else {
                // Android 9-: সরাসরি public Pictures ফোল্ডারে লেখা
                // (WRITE_EXTERNAL_STORAGE manifest-এ আছে; runtime grant না থাকলে SecurityException)
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                    albumName
                )
                if (!dir.exists()) dir.mkdirs()
                put(MediaStore.Images.Media.DATA, File(dir, fileName).absolutePath)
            }
        }

        val uri = resolver.insert(imageCollection(), values)
            ?: throw IllegalStateException("MediaStore insert returned null")

        val out = resolver.openOutputStream(uri)
            ?: throw IllegalStateException("OutputStream is null")
        FileInputStream(srcPath).use { input ->
            out.use { output -> input.copyTo(output) }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    /// নিজের সেভ করা (same album+name) এন্ট্রি মুছে দেয়।
    /// Android 10+: নিজের contribute করা ফাইলে permission লাগে না।
    private fun deleteFromGallery(fileName: String): Int {
        val resolver = applicationContext.contentResolver
        val selection: String
        val selectionArgs: Array<String>
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            selection =
                "${MediaStore.Images.Media.RELATIVE_PATH}=? AND ${MediaStore.Images.Media.DISPLAY_NAME}=?"
            selectionArgs = arrayOf(relativePath(), fileName)
        } else {
            selection =
                "${MediaStore.Images.Media.DATA} LIKE ? AND ${MediaStore.Images.Media.DISPLAY_NAME}=?"
            selectionArgs = arrayOf("%${relativePath()}%", fileName)
        }
        return resolver.delete(imageCollection(), selection, selectionArgs)
    }

    /// যেকোনো এক্সপোর্ট ফাইল (ZIP/PDF/CSV) সিস্টেম শেয়ার শিটে পাঠায়।
    private fun shareFile(path: String, mime: String): Boolean {
        val file = File(path)
        if (!file.exists()) throw IllegalStateException("File not found: $path")
        val uri = FileProvider.getUriForFile(
            applicationContext,
            "${applicationContext.packageName}.fileprovider",
            file
        )
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, "Share"))
        return true
    }

    /// ডাউনলোড করা APK ইনস্টলার চালু করে।
    private fun installApk(path: String): Boolean {
        val file = File(path)
        if (!file.exists()) throw IllegalStateException("APK file not found: $path")
        val uri = FileProvider.getUriForFile(
            applicationContext,
            "${applicationContext.packageName}.fileprovider",
            file
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return true
    }

    /// সিস্টেম ভিউয়ারে ফাইল খোলে (PDF/ইমেজ — ACTION_VIEW)।
    private fun viewFile(path: String, mime: String): Boolean {
        val file = File(path)
        if (!file.exists()) throw IllegalStateException("File not found: $path")
        val uri = FileProvider.getUriForFile(
            applicationContext,
            "${applicationContext.packageName}.fileprovider",
            file
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
        return true
    }

    /// SAF ট্রি থেকে বাছাই করা ফোল্ডারের ফাইলগুলো ক্যাশের folder_import/-এ
    /// কপি (স্টেজ) করে — ব্যাকগ্রাউন্ড থ্রেডে। রিটার্ন: স্টেজ হওয়া ফাইলসংখ্যা।
    /// সাব-ফোল্ডার ভেতরে ঢোকে না — শুধু বাছাই করা ফোল্ডারের সরাসরি ফাইল।
    private fun stageFolder(treeUri: Uri): Int {
        val resolver = applicationContext.contentResolver
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri =
            DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, rootDocId)
        val stageDir = File(cacheDir, "folder_import")
        stageDir.deleteRecursively()
        stageDir.mkdirs()
        var count = 0
        resolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE
            ),
            null, null, null
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                val mime = cursor.getString(2)
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                val name = cursor.getString(1) ?: continue
                if (name.startsWith(".")) continue
                val docId = cursor.getString(0)
                val fileUri =
                    DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                val dest = File(stageDir, name)
                try {
                    resolver.openInputStream(fileUri)?.use { input ->
                        dest.outputStream().use { output -> input.copyTo(output) }
                    } ?: continue
                    count++
                } catch (e: Exception) {
                    dest.delete()
                }
            }
        }
        return count
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?
    ) {
        // image_cropper (uCrop, request 69)-এর পরিচিত রেস: একই method-channel
        // রিপ্লাই দুইবার জমা হলে নেটিভ দিক "Reply already submitted" ছুঁড়ে
        // ActivityThread.deliverResults থেকে পুরো অ্যাপ ক্র্যাশ করায়
        // (upstream issue #189, এখনো unfixed)। প্রথম রিপ্লাই ডার্টে পৌঁছে
        // যাওয়ার পরেই দ্বিতীয়টা আসে — তাই শুধু এই নির্দিষ্ট ব্যতিক্রমটা
        // লগে ফেলে দিলেই ক্র্যাশ বন্ধ; অন্য IllegalStateException আটকাই না।
        try {
            super.onActivityResult(requestCode, resultCode, data)
        } catch (e: IllegalStateException) {
            if (e.message?.contains("Reply already submitted") == true) {
                Log.w(
                    "MainActivity",
                    "activity-result double-reply ignored (request=$requestCode, result=$resultCode)",
                    e
                )
            } else {
                throw e
            }
        }
        if (requestCode == 3001) {
            val pending = folderStageResult
            folderStageResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                pending?.success(null) // বাতিল
                return
            }
            Thread {
                try {
                    val count = stageFolder(uri)
                    runOnUiThread { pending?.success(count) }
                } catch (e: Exception) {
                    runOnUiThread { pending?.error("STAGE_FAILED", e.message, null) }
                }
            }.start()
        }
    }

    /// রিপোর্ট ফরমের মতো টেক্সট সিস্টেম শেয়ার শিটে পাঠায় (WhatsApp/SMS ইত্যাদি)।
    private fun shareText(text: String): Boolean {
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        startActivity(Intent.createChooser(intent, "Share"))
        return true
    }

    // --------------------------------------------------------- বার্তার অ্যালার্ট
    /**
     * নতুন বার্তা = হেড-আপ নোটিফিকেশন (সিস্টেম-নোটিফিকেশন সুর + ভাইব্রেশন)।
     *
     * কেন নেটিভ, প্লাগিন নয়: `flutter_local_notifications`/`audioplayers` যোগ করলে
     * Gradle-এর নতুন নির্ভরতা আর Android SDK 37-এর ঝামেলা ফিরে আসে (মাপা অভিজ্ঞতা:
     * `permission_handler_android`)। যা দরকার তা ফ্রেমওয়ার্ক API-তেই আছে।
     */
    private fun notifAllowed(): Boolean {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        return if (Build.VERSION.SDK_INT >= 33) {
            ActivityCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS") ==
                    PackageManager.PERMISSION_GRANTED && nm.areNotificationsEnabled()
        } else {
            nm.areNotificationsEnabled()
        }
    }

    private fun ensureNotifChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHAT_CHANNEL) != null) return
        val channel = NotificationChannel(
            CHAT_CHANNEL,
            "বার্তা",
            NotificationManager.IMPORTANCE_HIGH   // হেড-আপ + শব্দ (low importance হলে টোস্ট-সাইলেন্ট)
        ).apply {
            description = "নতুন বার্তার শব্দ ও ভাইব্রেশন"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 220, 140, 220)
            setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION), null)
        }
        nm.createNotificationChannel(channel)
    }

    /**
     * নোটিশ-চ্যানেল: হেড-আপে দেখা যাবে, কিন্তু চ্যানেল নিজে **নীরব** — শব্দ ও
     * স্পন্দন `noticeAlert` (ToneGenerator + Vibrator) করে। ফলে ব্যবহারকারী
     * বার্তা-চ্যানেলের সুর বন্ধ করলেও নোটিশের «টং» ঠিক থাকে, আর দুটি শব্দ
     * একসাথে বাজে না।
     */
    private fun ensureNoticeChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CH_NOTICE) != null) return
        val channel = NotificationChannel(
            CH_NOTICE,
            "নোটিশ",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "প্রাতিষ্ঠানিক নোটিশ — শব্দ অ্যাপ নিজে (সংক্ষিপ্ত টং) করে"
            enableVibration(false)
            setSound(null, null)
        }
        nm.createNotificationChannel(channel)
    }

    /** একই `id` = একই নোটিফিকেশন — বারবার এলেও স্ট্যাক ভরপূর হয় না, শুধু টেক্সট বদলায়। */
    private fun postMessageNotif(
        idStr: String,
        title: String,
        body: String,
        notice: Boolean = false
    ): Boolean {
        return try {
            if (notice) ensureNoticeChannel() else ensureNotifChannel()
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            if (!nm.areNotificationsEnabled()) return false
            val open = packageManager.getLaunchIntentForPackage(packageName)
            val flags = if (open != null) {
                PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0))
            } else null
            val n = NotificationCompat.Builder(this, if (notice) CH_NOTICE else CHAT_CHANNEL)
                .setSmallIcon(
                    if (notice) android.R.drawable.ic_dialog_info
                    else android.R.drawable.ic_dialog_email
                )
                .setContentTitle(title.take(80))
                .setContentText(body.take(200))
                .setStyle(NotificationCompat.BigTextStyle().bigText(body.take(400)))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setContentIntent(flags)
                .setOnlyAlertOnce(true)   // একই conv-এর বার্তা-আপডেটে শব্দ বারবার বাজবে না
                .setAutoCancel(true)
                .build()
            nm.notify(idStr.hashCode(), n)
            true
        } catch (e: Exception) {
            Log.w(TAG, "notifyMessage failed: ${e.message}")
            false
        }
    }

    /**
     * সংক্ষিপ্ত «টং» — ToneGenerator-এর `TONE_PROP_ACK` (দুই-ধাপের স্বীকৃতি-সুর)।
     * কোনো অডিও-ফাইল/প্লাগইন লাগে না; STREAM_NOTIFICATION-এ বাজে, তাই ফোনের
     * নোটিফিকেশন-ভলিউম ও সাইলেন্ট-নীতি মানে। শেষে জেনারেটর ছাড়া হয়।
     */
    private fun playNoticeTone(ms: Int) {
        var tg: ToneGenerator? = null
        try {
            tg = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 85)
            tg.startTone(ToneGenerator.TONE_PROP_ACK, ms)
            val gen = tg
            Handler(Looper.getMainLooper()).postDelayed({
                try { gen.release() } catch (_: Exception) {}
            }, (ms + 200).toLong())
        } catch (e: Exception) {
            try { tg?.release() } catch (_: Exception) {}
            Log.w(TAG, "notice tone failed: ${e.message}")
        }
    }

    private fun vibrateFor(ms: Int) {
        try {
            val vm = if (Build.VERSION.SDK_INT >= 31) {
                (getSystemService(VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(VIBRATOR_SERVICE) as? android.os.Vibrator
            } ?: return
            if (!vm.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= 26) {
                vm.vibrate(VibrationEffect.createOneShot(ms.toLong(), VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vm.vibrate(ms.toLong())
            }
        } catch (e: Exception) {
            Log.w(TAG, "vibrate failed: ${e.message}")
        }
    }

    // ------------------------------------------------- #৮২ ইনকামিং রিংটোন
    /**
     * রিংটোন + ভাইব্রেশন চালু — **অ্যাপ সামনে থাকলে** নোটিফিকেশন-চ্যানেল বাজে না
     * (`CallRingPolicy.shouldRing`), তাই এটিই শব্দের একমাত্র উৎস; ব্যাকগ্রাউন্ডে
     * নোটিফিকেশন বাজে, আর Dart সেখানে এটি ডাকে না → দ্বৈত শব্দ হয় না।
     *
     * API ২৮+ `Ringtone.isLooping`; তার নিচে ৩.২ সে. পরপর আবার বাজানো হয়।
     * ৪৫ সেকেন্ডে নিজেই থামে (সার্ভারের রিং-টাইমআউটের সমান) — Dart/প্রসেস মরে
     * গেলেও ফোন চিরকাল বাজতে থাকবে না।
     */
    private fun startRingtone(): Boolean = try {
        stopRingtone()
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val r: Ringtone? = RingtoneManager.getRingtone(applicationContext, uri)
        if (r == null) Log.w(TAG, "ringStart: ডিফল্ট রিংটোন নেই — শুধু ভাইব্রেশন")
        else {
            if (Build.VERSION.SDK_INT >= 26) {
                r.audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            }
            if (Build.VERSION.SDK_INT >= 28) r.isLooping = true
            r.play()
            ringtone = r
        }
        ringVibrate(true)
        val h = Handler(Looper.getMainLooper())
        ringHandler = h
        // লুপ-সাপোর্ট (API ২৮+) না-থাকলে ৩.২ সে. পরপর আবার বাজানো হয়
        if (r != null && Build.VERSION.SDK_INT < 28) {
            h.postDelayed(object : Runnable {
                override fun run() {
                    val tone = ringtone ?: return
                    try {
                        tone.stop()
                        tone.play()
                    } catch (_: Exception) {}
                    h.postDelayed(this, 3200)
                }
            }, 3200)
        }
        h.postDelayed({ stopRingtone() }, 45_000)   // সময়-ক্যাপ
        true
    } catch (e: Exception) {
        Log.w(TAG, "ringStart failed: ${e.message}")
        false
    }

    private fun stopRingtone() {
        try {
            ringHandler?.removeCallbacksAndMessages(null)
        } catch (_: Exception) {}
        ringHandler = null
        try {
            ringtone?.stop()
        } catch (_: Exception) {}
        ringtone = null
        ringVibrate(false)
    }

    /** [on] হলে প্যাটার্নে লুপ-ভাইব্রেশন, না-হলে বাতিল। */
    private fun ringVibrate(on: Boolean) {
        try {
            val vm = if (Build.VERSION.SDK_INT >= 31) {
                (getSystemService(VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(VIBRATOR_SERVICE) as? Vibrator
            } ?: return
            if (!vm.hasVibrator()) return
            if (!on) {
                vm.cancel()
                return
            }
            val pattern = longArrayOf(0, 400, 250, 400, 250, 400)
            if (Build.VERSION.SDK_INT >= 26) {
                vm.vibrate(VibrationEffect.createWaveform(pattern, 1))
            } else {
                @Suppress("DEPRECATION")
                vm.vibrate(pattern, 1)
            }
        } catch (e: Exception) {
            Log.w(TAG, "ringVibrate failed: ${e.message}")
        }
    }

    override fun onDestroy() {
        // স্ক্রিন/Activity মরে গেলেও টোন বেজে চললে ব্যবহারকারী চাইছেন না সেটি
        stopRingtone()
        super.onDestroy()
    }

    // ------------------------------------------------- P৫ ব্যাকগ্রাউন্ড কল-গার্ড
    /**
     * Doze ব্যাটারি-অপ্টিমাইজেশন থেকে এই অ্যাপ বাদ পড়েছে কি না।
     *
     * কেন এত কাণ্ড: স্ক্রিন অফ করার ~১-২ মিনিট পর Doze নেটওয়ার্ক-অ্যাক্সেস
     * জাম করে রাখে — ws সকেট মরে, `ring` পৌঁছায় না (মেপা: `/health`-এ
     * `sockets` ২→০)। রিডায়ারেস/ফোরগ্রাউন্ড-সার্ভিস দুটোই সাশ্রয়ী মোডে
     * দুর্বল; এই এক্সেম্পশন-টাই আসল প্রতিরোধ (ব্যবহারকারীর সম্মতিতে ডায়ালগ)।
     */
    private fun isBatteryIgnoring(): Boolean = try {
        val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
        pm.isIgnoringBatteryOptimizations(packageName)
    } catch (e: Exception) {
        Log.w(TAG, "battery status failed: ${e.message}")
        false
    }

    private fun requestIgnoreBattery(): Boolean = try {
        // ১) সোজা সিস্টেম-ডায়ালগ: "এই অ্যাপকে ব্যাটারি-অপ্টিমাইজেশন থেকে
        //    বাদ দেবেন?" — ব্যবহারকারী হ্যাঁ বললে Doze আর সকেট মারে না
        startActivity(
            Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        true
    } catch (e: Exception) {
        // ২) অ্যাকশনটি না-থাকলে অপ্টিমাইজেশন-তালিকার পাতা, ৩) সেটিও না-খুললে
        //    অ্যাপ-ইনফো — কোনোটিই না-চললে স্ট্যাটাস ফলস, ক্র্যাশ নয়
        try {
            startActivity(
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (e2: Exception) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null)
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                true
            } catch (e3: Exception) {
                Log.w(TAG, "battery request failed: ${e3.message}")
                false
            }
        }
    }

    /** হুয়াওয়ে/রেডমিতে অটো-স্টার্ট পাতা (ROM সেটি বন্ধ রাখলে রিং-ই আসে না);
     *  পাতা না-খুললে অন্তত অ্যাপ-ইনফো দেখিয়ে দেওয়া যায়। */
    private fun openAutostartSettings(): Boolean {
        val candidates = listOf(
            // Huawei EMUI
            ComponentName("com.huawei.systemmanager",
                "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            ComponentName("com.huawei.systemmanager",
                "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity"),
            // Xiaomi MIUI
            ComponentName("com.miui.securitycenter",
                "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            // Oppo / Vivo / Samsung-এর সাধারণ পোর্টাল
            ComponentName("com.coloros.safecenter",
                "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.vivo.permissionmanager",
                "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
        )
        for (c in candidates) {
            try {
                val i = Intent().setComponent(c).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (packageManager.resolveActivity(i, 0) != null) {
                    startActivity(i)
                    return true
                }
            } catch (e: Exception) { /* পরেরটি চেষ্টা */ }
        }
        return try {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: Exception) {
            Log.w(TAG, "autostart settings failed: ${e.message}")
            false
        }
    }

    private fun romName(): String {
        val m = Build.MANUFACTURER.lowercase()
        return when {
            m.contains("huawei") || m.contains("honor") -> "huawei"
            m.contains("xiaomi") || m.contains("redmi") || m.contains("poco") -> "miui"
            m.contains("oppo") || m.contains("realme") || m.contains("oneplus") -> "coloros"
            m.contains("vivo") -> "vivo"
            m.contains("samsung") -> "samsung"
            else -> "other"
        }
    }

    /**
     * লক-স্ক্রিনে রিং UI: **full-screen intent** নোটিফিকেশন (`category=CALL`)।
     *
     * Android 14+ এ FSI কেবল "phone/alarms" অ্যাপেই ডিফল্ট-গ্রান্টেড — তাই
     * `guardStatus.fullScreenAllowed` দেখে না-মিললে Dart সেটিংসে ব্যাখ্যা
     * দেখায় (না-চালু থাকলে হেড-আপ + শব্দ তবু আসে, শুধু লক-স্ক্রিন UI হয় না)।
     */
    private fun postIncomingCallNotif(idStr: String, title: String, body: String): Boolean =
        try {
            CallGuardService.start(applicationContext, "call")
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            if (!nm.areNotificationsEnabled()) return false
            val open = packageManager.getLaunchIntentForPackage(packageName) ?: return false
            open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            val pi = PendingIntent.getActivity(
                this, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            // রিংটোন + ভাইব্রেশন চ্যানেলেই (CH_CALL) বাঁধা — এখানে আলাদা
            // .sound দিলে পুরনো অ্যান্ড্রয়েডে দ্বৈত-শব্দ হত
            val n = NotificationCompat.Builder(this, CallGuardService.ringChannel())
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle(title.take(80))
                .setContentText(body.take(120))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setContentIntent(pi)
                .setFullScreenIntent(pi, true)
                .setAutoCancel(true)
                .setTimeoutAfter(30_000L)   // ৩০ সে.-এ আপনি-মুছে যায় (রিং-টাইমআউট ৪৫ সে.)
                .build()
            nm.notify(CallGuardService.NOTIF_ID + 1, n)
            true
        } catch (e: Exception) {
            Log.w(TAG, "incoming-call notif failed: ${e.message}")
            false
        }
}