package app.qbackup.qbackup

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private var channel: MethodChannel? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingStorageResult: MethodChannel.Result? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    /**
     * 应用是不是被任务栏通知点开的。
     *
     * 冷启动时 Dart 侧还没注册通道，原生这时调过去会丢，所以先记下来，
     * 等 Dart 主动调 `consumeOpenTasks` 再交出去。
     */
    private var pendingOpenTasks = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingOpenTasks = intent?.getBooleanExtra(EXTRA_OPEN_TASKS, false) == true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/foreground"
        )
        this.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val taskName = call.argument<String>("taskName") ?: ""
                    RunForegroundService.start(this, taskName)
                    result.success(null)
                }
                "update" -> {
                    RunForegroundService.update(
                        this,
                        call.argument<Int>("done") ?: 0,
                        call.argument<Int>("total") ?: 0
                    )
                    result.success(null)
                }
                "stop" -> {
                    RunForegroundService.stop(this)
                    result.success(null)
                }
                "consumeOpenTasks" -> {
                    val pending = pendingOpenTasks
                    pendingOpenTasks = false
                    result.success(pending)
                }
                else -> result.notImplemented()
            }
        }
        // 用系统文件管理器打开目录。SAF 选出来的 content:// 直接交给 DocumentsUI；
        // 普通路径走 FileProvider，避免 Android 7+ 的 FileUriExposedException。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/folder"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openFolder" -> {
                    val path = call.argument<String>("path")?.trim().orEmpty()
                    if (path.isEmpty()) {
                        result.error("openFolder", "empty path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val isTreeUri = path.startsWith("content://")
                        val uri = if (isTreeUri) {
                            Uri.parse(path)
                        } else {
                            FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                File(path)
                            )
                        }
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setData(uri)
                            if (!isTreeUri) type = "resource/folder"
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("openFolder", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // 备份导出：file_selector 在 Android 上没有「另存为」，这里用 SAF
        // ACTION_CREATE_DOCUMENT 选目标文档，再按返回的 content:// URI 写字节。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/document"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickSaveFile" -> {
                    if (pendingSaveResult != null) {
                        result.error("busy", "save dialog already open", null)
                        return@setMethodCallHandler
                    }
                    val suggestedName =
                        call.argument<String>("suggestedName")?.trim().orEmpty()
                    val mimeType =
                        call.argument<String>("mimeType") ?: "application/zip"
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        if (suggestedName.isNotEmpty()) {
                            putExtra(Intent.EXTRA_TITLE, suggestedName)
                        }
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    }
                    try {
                        pendingSaveResult = result
                        startActivityForResult(intent, REQUEST_SAVE_DOCUMENT)
                    } catch (e: Exception) {
                        pendingSaveResult = null
                        result.error("pickSaveFile", e.message, null)
                    }
                }
                "writeFile" -> {
                    val uri = call.argument<String>("uri")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (uri.isNullOrEmpty() || bytes == null) {
                        result.error("writeFile", "missing uri or bytes", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val stream = contentResolver.openOutputStream(Uri.parse(uri))
                            if (stream == null) {
                                throw IllegalStateException("cannot open output stream")
                            }
                            stream.use {
                                it.write(bytes)
                                it.flush()
                            }
                            runOnUiThread { result.success(null) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("writeFile", e.message, null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        // 通知权限：由 Dart 首帧后检测，缺权限时弹应用内提示框并引导到
        // 系统通知设置页，不在启动时直接弹系统权限框。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/notifications"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(hasNotificationPermission())
                "openSettings" -> {
                    try {
                        openNotificationSettings()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("openSettings", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // 本地文件扫描需要共享存储访问权限：Android 11+ 申请「所有文件访问」，
        // 更低版本申请读写权限；未授权时扫描会拿到空目录，导致快照与差异都为空。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/storage"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAccess" -> result.success(hasStorageAccess())
                "requestAccess" -> requestStorageAccess(result)
                else -> result.notImplemented()
            }
        }
        RunForegroundService.cancelHandler = {
            channel.invokeMethod("cancel", null)
        }
        // 局域网前台服务：局域网开启期间保持后台/锁屏接收，通知栏可退出。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/lan_service"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    LanForegroundService.start(this)
                    result.success(null)
                }
                "stop" -> {
                    LanForegroundService.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // 局域网：读取设备名称、公共下载目录、获取/释放 Wi-Fi 多播锁（UDP 发现需要）。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.qbackup/lan"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "downloadDirectory" -> {
                    try {
                        result.success(
                            Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_DOWNLOADS
                            ).absolutePath
                        )
                    } catch (e: Exception) {
                        result.success(null)
                    }
                }
                "deviceName" -> {
                    val name = try {
                        Settings.Global.getString(
                            contentResolver,
                            Settings.Global.DEVICE_NAME
                        )?.trim().orEmpty().ifEmpty { Build.MODEL }
                    } catch (e: Exception) {
                        Build.MODEL
                    }
                    result.success(name)
                }
                "acquireMulticastLock" -> {
                    try {
                        val wifi = applicationContext.getSystemService(
                            Context.WIFI_SERVICE
                        ) as WifiManager
                        val lock = multicastLock ?: wifi.createMulticastLock(
                            "qbackup-lan"
                        ).apply { setReferenceCounted(false) }
                        if (!lock.isHeld) lock.acquire()
                        multicastLock = lock
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("multicast", e.message, null)
                    }
                }
                "releaseMulticastLock" -> {
                    try {
                        multicastLock?.let { if (it.isHeld) it.release() }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("multicast", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        return NotificationManagerCompat.from(this).areNotificationsEnabled()
    }

    private fun openNotificationSettings() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                }
            }
            startActivity(intent)
        } catch (e: Exception) {
            // 部分 ROM 没有应用通知设置页：退回应用详情页（权限入口在那里）。
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                }
            )
        }
    }

    private fun hasStorageAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestStorageAccess(result: MethodChannel.Result) {
        if (hasStorageAccess()) {
            result.success(true)
            return
        }
        if (pendingStorageResult != null) {
            result.error("busy", "storage permission request already open", null)
            return
        }
        pendingStorageResult = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION
                ).apply {
                    data = Uri.parse("package:$packageName")
                }
                try {
                    startActivityForResult(intent, REQUEST_STORAGE_ACCESS)
                } catch (e: Exception) {
                    startActivityForResult(
                        Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                        REQUEST_STORAGE_ACCESS
                    )
                }
            } else {
                requestPermissions(
                    arrayOf(
                        Manifest.permission.READ_EXTERNAL_STORAGE,
                        Manifest.permission.WRITE_EXTERNAL_STORAGE
                    ),
                    REQUEST_STORAGE_PERMISSIONS
                )
            }
        } catch (e: Exception) {
            pendingStorageResult = null
            result.error("requestAccess", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_STORAGE_ACCESS) {
            val pending = pendingStorageResult
            pendingStorageResult = null
            pending?.success(hasStorageAccess())
            return
        }
        if (requestCode == REQUEST_SAVE_DOCUMENT) {
            val pending = pendingSaveResult
            pendingSaveResult = null
            if (pending != null) {
                if (resultCode == Activity.RESULT_OK) {
                    pending.success(data?.data?.toString())
                } else {
                    pending.success(null)
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == REQUEST_STORAGE_PERMISSIONS) {
            val pending = pendingStorageResult
            pendingStorageResult = null
            pending?.success(hasStorageAccess())
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra(EXTRA_OPEN_TASKS, false)) {
            pendingOpenTasks = false
            // 应用还活着，直接通知 Dart 切页面。
            channel?.invokeMethod("openTasks", null)
        }
    }

    override fun onDestroy() {
        RunForegroundService.cancelHandler = null
        channel = null
        val finishing = isFinishing
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            // 忽略：进程退出时系统会回收。
        }
        multicastLock = null
        super.onDestroy()
        if (finishing) {
            // 返回键/正常结束界面：引擎即将销毁，连前台服务一起清掉并按
            // 彻底退出处理，避免进程被局域网/同步前台服务继续留在后台。
            AppExit.exit(this)
        }
    }

    companion object {
        /** 通知里带这个 extra，表示「点了通知，请打开任务页」。 */
        const val EXTRA_OPEN_TASKS = "app.qbackup.OPEN_TASKS"

        private const val REQUEST_SAVE_DOCUMENT = 4301
        private const val REQUEST_STORAGE_ACCESS = 4302
        private const val REQUEST_STORAGE_PERMISSIONS = 4303
    }
}
