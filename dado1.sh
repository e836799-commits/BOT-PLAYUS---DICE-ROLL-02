mkdir -p $(dirname app/build.gradle.kts)
cat > app/build.gradle.kts <<'EOF_0'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.bot.dados"
    compileSdk = 34
    defaultConfig {
        applicationId = "com.bot.dados"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
EOF_0
mkdir -p $(dirname app/src/main/AndroidManifest.xml)
cat > app/src/main/AndroidManifest.xml <<'EOF_1'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PROJECTION" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <application
        android:allowBackup="false"
        android:label="Dice Bot"
        android:theme="@android:style/Theme.Material.NoActionBar">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <service
            android:name=".CaptureService"
            android:exported="false"
            android:foregroundServiceType="mediaProjection" />
        <service
            android:name=".BotService"
            android:exported="true"
            android:label="Dice Bot"
            android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
            <intent-filter>
                <action android:name="android.accessibilityservice.AccessibilityService" />
            </intent-filter>
            <meta-data
                android:name="android.accessibilityservice"
                android:resource="@xml/accessibility_config" />
        </service>
    </application>
</manifest>
EOF_1
mkdir -p $(dirname app/src/main/java/com/bot/dados/BotService.kt)
cat > app/src/main/java/com/bot/dados/BotService.kt <<'EOF_2'
package com.bot.dados

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

class BotService : AccessibilityService() {
    private val ui = Handler(Looper.getMainLooper())
    private var wm: WindowManager? = null
    private var hud: LinearLayout? = null
    private var btn: Button? = null
    private var tvState: TextView? = null
    private var tvDice: TextView? = null
    private var tvRounds: TextView? = null

    private fun bg(color: Int, r: Float): GradientDrawable {
        val g = GradientDrawable()
        g.setColor(color)
        g.cornerRadius = r
        return g
    }

    override fun onServiceConnected() {
        Shared.botService = this
        val d = resources.displayMetrics.density
        val w = getSystemService(WindowManager::class.java)
        wm = w
        val box = LinearLayout(this)
        box.orientation = LinearLayout.VERTICAL
        box.setPadding((12 * d).toInt(), (8 * d).toInt(), (12 * d).toInt(), (10 * d).toInt())
        box.background = bg(0xEE14142E.toInt(), 16 * d)

        val row = LinearLayout(this)
        row.orientation = LinearLayout.HORIZONTAL
        row.gravity = Gravity.CENTER_VERTICAL
        val b = Button(this)
        b.text = "▶"
        b.textSize = 18f
        b.setTextColor(0xFF14142E.toInt())
        b.background = bg(0xFFFFD24A.toInt(), 12 * d)
        b.setOnClickListener {
            if (DiceBot.running) {
                DiceBot.stop = true
            } else if (!Shared.captureOn) {
                Toast.makeText(this, "Primero inicia la captura en la app", Toast.LENGTH_LONG).show()
            } else {
                DiceBot.start(this)
            }
        }
        row.addView(b, LinearLayout.LayoutParams((48 * d).toInt(), (40 * d).toInt()))
        val s = TextView(this)
        s.setTextColor(Color.WHITE)
        s.textSize = 15f
        s.typeface = Typeface.DEFAULT_BOLD
        s.setPadding((12 * d).toInt(), 0, 0, 0)
        row.addView(s)
        box.addView(row)

        val t1 = TextView(this)
        t1.setTextColor(Color.WHITE)
        t1.textSize = 16f
        t1.setPadding(0, (6 * d).toInt(), 0, 0)
        box.addView(t1)
        val t2 = TextView(this)
        t2.setTextColor(0xFFB8BCD6.toInt())
        t2.textSize = 12f
        box.addView(t2)

        val lp = WindowManager.LayoutParams(
            (resources.displayMetrics.widthPixels * 0.94f).toInt(),
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        )
        lp.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        lp.y = (4 * d).toInt()
        w.addView(box, lp)
        hud = box
        btn = b
        tvState = s
        tvDice = t1
        tvRounds = t2
        Shared.onChange = { ui.post { refresh() } }
        refresh()
    }

    private fun refresh() {
        tvState?.text = "● " + Shared.state
        tvState?.setTextColor(Shared.stateColor)
        val dv = Shared.dice
        tvDice?.text = if (dv.isEmpty()) "🎲  –  –  –  –" else "🎲  " + dv.joinToString("  +  ") + "  =  " + Shared.sum
        tvRounds?.text = (0..2).joinToString("      ") { i ->
            "R" + (i + 1) + " " + (if (Shared.sums[i] > 0) "✔ " + Shared.sums[i] + " (" + Shared.lats[i] + " ms)" else "·")
        }
        btn?.text = if (DiceBot.running) "■" else "▶"
    }

    // Varios toques en un solo gesto, escalonados 'gap' ms.
    fun tapSeq(xs: FloatArray, ys: FloatArray, gap: Long) {
        val g = GestureDescription.Builder()
        for (i in xs.indices) {
            val p = Path()
            p.moveTo(xs[i], ys[i])
            g.addStroke(GestureDescription.StrokeDescription(p, i * gap, 12))
        }
        dispatchGesture(g.build(), null, null)
    }

    override fun onAccessibilityEvent(e: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    override fun onDestroy() {
        Shared.botService = null
        Shared.onChange = null
        try { hud?.let { wm?.removeView(it) } } catch (e: Exception) {}
        super.onDestroy()
    }
}
EOF_2
mkdir -p $(dirname app/src/main/java/com/bot/dados/CaptureService.kt)
cat > app/src/main/java/com/bot/dados/CaptureService.kt <<'EOF_3'
package com.bot.dados

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.WindowManager

class CaptureService : Service() {
    private var projection: MediaProjection? = null
    private var reader: ImageReader? = null
    private var vd: VirtualDisplay? = null
    private var row = ByteArray(0)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("cap", "Captura", NotificationManager.IMPORTANCE_LOW))
        val n = Notification.Builder(this, "cap")
            .setContentTitle("Dice Bot: captura activa")
            .setSmallIcon(android.R.drawable.ic_menu_camera).build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(1, n)
        }
        val code = intent?.getIntExtra("code", 0) ?: 0
        @Suppress("DEPRECATION")
        val data = intent?.getParcelableExtra<Intent>("data")
        if (data == null) { stopSelf(); return START_NOT_STICKY }

        val mpm = getSystemService(MediaProjectionManager::class.java)
        val proj = mpm.getMediaProjection(code, data)
        projection = proj
        val thread = HandlerThread("cap")
        thread.start()
        val handler = Handler(thread.looper)
        proj.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() { Shared.captureOn = false }
        }, handler)

        val dm = DisplayMetrics()
        @Suppress("DEPRECATION")
        (getSystemService(WindowManager::class.java)).defaultDisplay.getRealMetrics(dm)
        val sw = dm.widthPixels
        val sh = dm.heightPixels
        val scale = if (sw > 576) 576f / sw else 1f
        val w = (sw * scale).toInt()
        val h = (sh * scale).toInt()
        val rd = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        reader = rd
        rd.setOnImageAvailableListener({ r ->
            val img = r.acquireLatestImage()
            if (img != null) {
                try {
                    val pl = img.planes[0]
                    val buf = pl.buffer
                    val rs = pl.rowStride
                    val ya = (h * 0.22).toInt()
                    val yb = if (Shared.calibrated) (h * 0.64).toInt() else (h * 0.97).toInt()
                    val px = IntArray((yb - ya) * w)
                    if (row.size < rs) row = ByteArray(rs)
                    val rb = row
                    for (y in ya until yb) {
                        buf.position(y * rs)
                        buf.get(rb, 0, minOf(rs, buf.remaining()))
                        val base = (y - ya) * w
                        for (x in 0 until w) {
                            val i = x * 4
                            px[base + x] = ((rb[i].toInt() and 255) shl 16) or
                                ((rb[i + 1].toInt() and 255) shl 8) or
                                (rb[i + 2].toInt() and 255)
                        }
                    }
                    Shared.frame = Frame(w, h, ya, yb, px, sw.toFloat() / w, SystemClock.uptimeMillis())
                } finally {
                    img.close()
                }
            }
        }, handler)
        vd = proj.createVirtualDisplay(
            "cap", w, h, dm.densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, rd.surface, null, handler
        )
        Shared.captureOn = true
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        Shared.captureOn = false
        vd?.release()
        reader?.close()
        projection?.stop()
        super.onDestroy()
    }
}
EOF_3
