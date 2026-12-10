package app.qbackup.qbackup

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private var channel: MethodChannel? = null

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
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4201)
        }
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
        RunForegroundService.cancelHandler = {
            channel.invokeMethod("cancel", null)
        }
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
        super.onDestroy()
    }

    companion object {
        /** 通知里带这个 extra，表示「点了通知，请打开任务页」。 */
        const val EXTRA_OPEN_TASKS = "app.qbackup.OPEN_TASKS"
    }
}
