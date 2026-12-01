package app.qbackup.qbackup

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
                else -> result.notImplemented()
            }
        }
        RunForegroundService.cancelHandler = {
            channel.invokeMethod("cancel", null)
        }
    }

    override fun onDestroy() {
        RunForegroundService.cancelHandler = null
        super.onDestroy()
    }
}
