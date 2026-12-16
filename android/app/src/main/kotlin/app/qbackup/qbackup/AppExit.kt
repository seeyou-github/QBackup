package app.qbackup.qbackup

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.Process

/**
 * 彻底退出应用：停掉局域网与同步两个前台服务（各自在 onDestroy 里释放锁、
 * 移除通知），稍后再结束进程。
 *
 * 前台服务只要还在，系统就会尽量保留进程；清除最近任务、通知栏「退出」、
 * 界面正常退出都必须显式停掉服务并清掉进程，否则会留下常驻通知或空壳进程。
 */
object AppExit {
    private const val KILL_DELAY_MS = 150L
    private var scheduled = false

    fun exit(context: Context) {
        val app = context.applicationContext
        stopQuietly(app, LanForegroundService::class.java)
        stopQuietly(app, RunForegroundService::class.java)
        if (scheduled) return
        scheduled = true
        // 给 stopService 一点时间走到 onDestroy（释放唤醒锁/多播锁并移除
        // 通知），再结束进程。
        Handler(Looper.getMainLooper()).postDelayed({
            Process.killProcess(Process.myPid())
        }, KILL_DELAY_MS)
    }

    private fun stopQuietly(context: Context, service: Class<*>) {
        try {
            context.stopService(Intent(context, service))
        } catch (_: Throwable) {
            // 服务未启动或已停止：忽略。
        }
    }
}
