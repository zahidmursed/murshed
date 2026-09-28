package com.madrasa.dakhilacamera

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.ActivityCompat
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
    private val channelName = "dakhila_camera/gallery"
    private val albumName = "DakhilaCamera"
    private var galleryReadResult: MethodChannel.Result? = null
    private var folderStageResult: MethodChannel.Result? = null

    companion object {
        /// Keystore-এ থাকা AES-256/GCM কীর alias। কী কখনো অ্যাপের বাইরে
        /// আসে না — তাই root করা ফোনেও SharedPreferences-এর সাইফারটেক্সট পড়া যায় না।
        private const val KEY_ALIAS = "dakhila_secure_prefs"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORM = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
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
}