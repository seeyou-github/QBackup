package app.qbackup.qbackup

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * 局域网服务的前台保活（dataSync）：应用切后台/锁屏后继续提供 HTTPS 接收
 * 与 UDP 发现，通知栏常驻「Sync · 局域网服务运行中」。
 *
 * 与 [RunForegroundService] 分开：局域网按「允许局域网设备连接」开关长期
 * 驻留，同步任务只是运行期间临时驻留。退出路径：
 * - 关闭开关 / 运行时停止：Dart 调用 `stop` → stopService；
 * - 通知栏「退出」：本服务 ACTION_EXIT → 停服务并彻底退出应用；
 * - 从最近任务划掉：onTaskRemoved → 停服务并彻底退出应用；
 * - Activity 正常结束：MainActivity.onDestroy 调 [AppExit]。
 */
class LanForegroundService : Service() {

    companion object {
        private const val CHANNEL_ID = "qbackup.lan"
        private const val NOTIFICATION_ID = 4202
        const val ACTION_EXIT = "app.qbackup.qbackup.LAN_EXIT"

        fun start(context: Context) {
            val intent = Intent(context, LanForegroundService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, LanForegroundService::class.java))
            } catch (_: Throwable) {
                // 服务未启动：忽略。
            }
        }
    }

    private var multicastLock: WifiManager.MulticastLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "局域网服务",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
        }
        acquireLocks()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_EXIT) {
            // 通知栏「退出」：停掉自己并彻底退出应用。
            stopForeground(STOP_FOREGROUND_REMOVE)
            releaseLocks()
            stopSelf()
            AppExit.exit(this)
            return START_NOT_STICKY
        }
        // START_NOT_STICKY：进程被杀后不能只把空壳服务拉起来——真正的
        // HTTPS/UDP 服务在 Flutter 侧，引擎没起来时拉起服务只会留下假通知。
        startForeground(NOTIFICATION_ID, buildNotification())
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 用户从最近任务划掉应用：必须彻底退出，不能因为前台服务继续驻留。
        stopForeground(STOP_FOREGROUND_REMOVE)
        releaseLocks()
        stopSelf()
        AppExit.exit(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                this.flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            flags
        )
        // 「退出」复用服务自身的 onStartCommand，不必注册额外广播接收器。
        val exit = PendingIntent.getService(
            this,
            1,
            Intent(this, LanForegroundService::class.java).apply {
                action = ACTION_EXIT
            },
            flags
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentTitle("Sync")
            .setContentText("局域网服务运行中")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(0, "退出", exit)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    /** 保持 CPU 唤醒与 Wi-Fi 多播：锁屏后仍能收探测、接文件。 */
    private fun acquireLocks() {
        if (wakeLock?.isHeld != true) {
            try {
                val manager = applicationContext.getSystemService(
                    Context.POWER_SERVICE
                ) as PowerManager
                wakeLock = manager.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "QBackup:lan"
                ).apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (_: Throwable) {
                // 拿不到唤醒锁不影响服务本身。
            }
        }
        if (multicastLock?.isHeld != true) {
            try {
                val wifi = applicationContext.getSystemService(
                    Context.WIFI_SERVICE
                ) as WifiManager
                multicastLock = wifi.createMulticastLock("QBackup:lan").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (_: Throwable) {
                // 权限不足或无 Wi-Fi：忽略。
            }
        }
    }

    private fun releaseLocks() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
            // 忽略：进程退出时系统也会回收。
        }
        wakeLock = null
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
            // 忽略。
        }
        multicastLock = null
    }
}
