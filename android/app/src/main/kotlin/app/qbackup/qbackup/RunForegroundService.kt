package app.qbackup.qbackup

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.net.wifi.WifiManager
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * 运行期间的前台服务（设计文档 §6.5）：dataSync 通知展示进度与取消，
 * 持有 PARTIAL_WAKE_LOCK，运行结束由 Dart 侧 stop。
 */
class RunForegroundService : Service() {

    companion object {
        const val ACTION_START = "app.qbackup.qbackup.RUN_START"
        const val ACTION_UPDATE = "app.qbackup.qbackup.RUN_UPDATE"
        const val ACTION_STOP = "app.qbackup.qbackup.RUN_STOP"
        const val ACTION_CANCEL = "app.qbackup.qbackup.RUN_CANCEL"

        private const val CHANNEL_ID = "qbackup.run"
        private const val NOTIFICATION_ID = 4201

        /** 通知“取消”按钮回调；由 MainActivity 注册为转发到 Flutter。 */
        var cancelHandler: (() -> Unit)? = null

        fun start(context: Context, taskName: String) {
            val intent = Intent(context, RunForegroundService::class.java).apply {
                action = ACTION_START
                putExtra("taskName", taskName)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(context: Context, done: Int, total: Int) {
            val intent = Intent(context, RunForegroundService::class.java).apply {
                action = ACTION_UPDATE
                putExtra("done", done)
                putExtra("total", total)
            }
            context.startService(intent)
        }

        fun stop(context: Context) {
            context.startService(
                Intent(context, RunForegroundService::class.java).apply {
                    action = ACTION_STOP
                }
            )
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var taskName: String = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "备份运行",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) return START_NOT_STICKY
        when (intent.action) {
            ACTION_START -> {
                taskName = intent.getStringExtra("taskName") ?: ""
                startForeground(NOTIFICATION_ID, buildNotification("准备中…"))
                acquireWakeLock()
            }
            ACTION_UPDATE -> {
                val done = intent.getIntExtra("done", 0)
                val total = intent.getIntExtra("total", 0)
                notify(buildNotification("$done/$total 个文件"))
            }
            ACTION_CANCEL -> {
                cancelHandler?.invoke()
                notify(buildNotification("正在取消…"))
            }
            ACTION_STOP -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                releaseWakeLock()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 从最近任务划掉应用：停掉自己并彻底退出，避免同步前台服务留下空壳。
        stopForeground(STOP_FOREGROUND_REMOVE)
        releaseWakeLock()
        stopSelf()
        AppExit.exit(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun notify(notification: Notification) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, notification)
    }

    private fun buildNotification(status: String): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        // 点通知回到任务页：带上 extra，前台由 onNewIntent 直接切页面，
        // 冷启动则由 Dart 启动后主动 consume 一次。
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                this.flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_OPEN_TASKS, true)
            },
            flags
        )
        val cancel = PendingIntent.getService(
            this,
            1,
            Intent(this, RunForegroundService::class.java).apply {
                action = ACTION_CANCEL
            },
            flags
        )
        val title = if (taskName.isEmpty()) "Sync" else "Sync · $taskName"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle(title)
            .setContentText(status)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(0, "取消", cancel)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private fun acquireWakeLock() {
        acquireCpuLock()
        acquireWifiLock()
    }

    /**
     * 屏幕关掉后 CPU 会进入休眠，正在跑的同步会被拖慢甚至被系统掐掉；
     * PARTIAL_WAKE_LOCK 只保 CPU 不保屏幕，正好够用。
     */
    private fun acquireCpuLock() {
        if (wakeLock?.isHeld == true) return
        val manager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = manager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "QBackup:run"
        ).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    /**
     * 同理，熄屏后 Wi-Fi 会被切到省电模式，吞吐掉到几百 KB/s；
     * high-perf 锁让传输在后台保持正常速度。
     */
    private fun acquireWifiLock() {
        if (wifiLock?.isHeld == true) return
        val manager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return
        try {
            wifiLock = manager.createWifiLock(
                WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                "QBackup:run"
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: SecurityException) {
            // 没拿到权限就只保 CPU，不影响传输本身。
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        wifiLock?.let { if (it.isHeld) it.release() }
        wifiLock = null
    }
}
