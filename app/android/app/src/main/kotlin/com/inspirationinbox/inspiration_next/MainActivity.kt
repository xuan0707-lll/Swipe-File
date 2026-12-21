package com.inspirationinbox.inspiration_next

import android.content.Intent
import android.content.ContentResolver
import android.content.pm.PackageManager
import android.net.Uri
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URI
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var scanning: MethodChannel.Result? = null
    private var picking: MethodChannel.Result? = null
    private val tileRequest = CaptureTileRequest()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inspiration.native")
            .apply { setMethodCallHandler(::handleNative) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        scanning?.success(null)
        scanning = null
        picking?.success(null)
        picking = null
        InboxDiscovery.cancel()
        tileRequest.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun handleNative(call: MethodCall, reply: MethodChannel.Result) {
        val text = call.arguments as? String
        try {
            when (call.method) {
                "support" -> reply.success(filesDir.absolutePath)
                "discover" -> {
                    val target = text?.let { InboxDiscovery.Target.of(it) }
                    if (target == null) {
                        reply.error("invalid", "请检查传入的内容。", null)
                        return
                    }
                    try {
                        InboxDiscovery.start(this, target) { found ->
                            if (found == null) {
                                reply.error("notFound", "未找到已配对的电脑，请检查局域网权限和电脑状态。", null)
                            } else {
                                reply.success(mapOf("host" to found.host, "port" to found.port))
                            }
                        }
                    } catch (_: InboxDiscovery.Busy) {
                        reply.error("busy", "正在查找电脑。", null)
                    }
                }
                "startUpdateDownload" -> {
                    val args = call.arguments as? Map<*, *>
                    val url = args?.get("url") as? String
                    val sha = args?.get("sha256") as? String
                    val version = args?.get("version") as? String ?: ""
                    if (url == null || sha == null) {
                        reply.error("invalid", "请检查传入的内容。", null)
                        return
                    }
                    try {
                        reply.success(UpdateDownload.start(this, url, sha, version))
                    } catch (e: IllegalArgumentException) {
                        reply.error("invalid", "更新地址无效，请重试。", null)
                    } catch (e: IllegalStateException) {
                        reply.error("unavailable", "系统下载器暂不可用。", null)
                    }
                }
                "updateDownloadStatus" -> reply.success(UpdateDownload.status(this))
                "cancelUpdateDownload" -> {
                    val removeFile = call.arguments as? Boolean ?: true
                    UpdateDownload.cancel(this, removeFile)
                    reply.success(true)
                }
                "clearUpdateDownload" -> {
                    UpdateDownload.clear(this)
                    reply.success(true)
                }
                "installUpdate" -> {
                    val path = text
                    if (path == null) {
                        reply.error("invalid", "请检查传入的内容。", null)
                        return
                    }
                    // Parsing the APK can take a moment; never on the UI thread.
                    keyExecutor.execute {
                        val result = runCatching { UpdateInstall.prepare(this, path) }
                        runOnUiThread {
                            if (isFinishing || isDestroyed ||
                                !lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) {
                                reply.error("background", "安装包已下载，请回到灵感库再点“立即更新”。", null)
                                return@runOnUiThread
                            }
                            result.mapCatching { UpdateInstall.launch(this, it) }.fold({ reply.success(it) }, { e ->
                                val reason = (e as? IllegalArgumentException)?.message
                                reply.error(reason ?: "install", when (reason) {
                                    "package", "signature" -> "安装包与当前应用不一致，已取消更新。"
                                    "invalid" -> "找不到有效的安装包，请重新下载。"
                                    else -> "无法打开系统安装器。"
                                }, null)
                            })
                        }
                    }
                }
                "captureSoundEnabled" -> reply.success(CaptureSound.enabled(this))
                "captureFailureAlertStatus" -> reply.success(CaptureAlerts.status(this))
                "enableCaptureFailureAlerts" -> {
                    CaptureAlerts.request(this)
                    reply.success(CaptureAlerts.status(this) == "ready")
                }
                "captureTileAdded" -> reply.success(CaptureSetup.tileAdded(this))
                "requestCaptureTile" -> tileRequest.request(this) { reply.success(it) }
                "setCaptureSound" -> {
                    val on = call.arguments as? Boolean
                    if (on == null) {
                        reply.error("invalid", "请检查传入的内容。", null)
                    } else {
                        CaptureSound.setEnabled(this, on)
                        reply.success(on)
                    }
                }
                "documents" -> {
                    val dir = File(filesDir, "Documents")
                    check(dir.isDirectory || dir.mkdirs())
                    reply.success(dir.absolutePath)
                }
                "saveKey", "readKey", "forgetKey" -> {
                    val store = DeviceCredential(noBackupFilesDir)
                    keyExecutor.execute {
                        try {
                            val result = when (call.method) {
                                "readKey" -> store.read()
                                "saveKey" -> {
                                    if (!store.present) CaptureSetup.beforeFirstPairing(applicationContext)
                                    store.save(requireNotNull(text))
                                    null
                                }
                                else -> { store.forget(); null }
                            }
                            reply.success(result)
                        } catch (_: Exception) {
                            reply.error("keystore", "无法访问本机配对凭据，请重新扫码。", null)
                        }
                    }
                }
                "openUrl" -> {
                    require(text != null && text.toByteArray().size <= 8192)
                    val uri = URI(text)
                    require(uri.scheme.equals("https", true) && uri.host != null && uri.userInfo == null)
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(uri.toASCIIString()))
                        .addCategory(Intent.CATEGORY_BROWSABLE))
                    reply.success(true)
                }
                "pickImage" -> {
                    if (scanning != null || picking != null) {
                        reply.error("busy", "请先完成当前操作。", null)
                        return
                    }
                    // A one-time URI grant for one selected item. No storage or
                    // photo-library permission, persistent URI grant or real path.
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("image/*")
                        .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(
                            "image/jpeg", "image/png", "image/webp", "image/gif"
                        ))
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    picking = reply
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, imageRequest)
                }
                "scan" -> {
                    if (scanning != null || picking != null) {
                        reply.error("busy", "请先完成当前操作。", null)
                        return
                    }
                    val intent = ScanOptions()
                        .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                        .setPrompt("请扫描电脑上的配对码")
                        .setBeepEnabled(false)
                        .setOrientationLocked(false)
                        .createScanIntent(this)
                    scanning = reply
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, scanRequest)
                }
                else -> reply.notImplemented()
            }
        } catch (_: Exception) {
            if (scanning === reply) scanning = null
            if (picking === reply) picking = null
            reply.error("native", when (call.method) {
                "scan" -> "无法打开相机，请检查权限。"
                "pickImage" -> "无法打开图片选择器。"
                "openUrl" -> "无法打开原链接。"
                else -> "无法访问本机目录。"
            }, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == imageRequest) {
            val reply = picking ?: return
            val uri = data?.data
            if (resultCode != RESULT_OK) {
                picking = null
                reply.success(null)
            } else if (uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT ||
                uri.authority.isNullOrBlank()) {
                picking = null
                reply.error("image", "无法读取所选图片。", null)
            } else {
                val resolver = applicationContext.contentResolver
                imageExecutor.execute {
                    val bytes = try {
                        resolver.openInputStream(uri)?.use { SelectedImage.read(it) }
                    } catch (_: Exception) {
                        null
                    }
                    runOnUiThread {
                        if (picking === reply) {
                            picking = null
                            if (bytes == null) {
                                reply.error("image", "无法读取图片，请选择不超过 8 MiB 的图片。", null)
                            } else {
                                reply.success(bytes)
                            }
                        }
                    }
                }
            }
            return
        }
        if (requestCode != scanRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val reply = scanning ?: return
        scanning = null
        if (checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            reply.error("cameraDenied", "请在系统设置中允许相机访问。", null)
        } else {
            reply.success(if (resultCode == RESULT_OK) data?.getStringExtra(Intents.Scan.RESULT) else null)
        }
    }

    private companion object {
        const val scanRequest = 0x5249
        const val imageRequest = 0x524a
        val keyExecutor = Executors.newSingleThreadExecutor()
        val imageExecutor = Executors.newSingleThreadExecutor()
    }
}
