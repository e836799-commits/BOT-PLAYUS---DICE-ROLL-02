mkdir -p $(dirname app/src/main/java/com/bot/dados/MainActivity.kt)
cat > app/src/main/java/com/bot/dados/MainActivity.kt <<'EOF_6'
package com.bot.dados

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

class MainActivity : Activity() {
    private lateinit var tvAcc: TextView
    private lateinit var tvCap: TextView
    private lateinit var tvLast: TextView
    private var dp = 1f

    private fun bg(color: Int, r: Float): GradientDrawable {
        val g = GradientDrawable()
        g.setColor(color)
        g.cornerRadius = r * dp
        return g
    }

    private fun text(t: String, size: Float, color: Int, bold: Boolean = false): TextView {
        val v = TextView(this)
        v.text = t
        v.textSize = size
        v.setTextColor(color)
        if (bold) v.typeface = Typeface.DEFAULT_BOLD
        return v
    }

    private fun card(): LinearLayout {
        val c = LinearLayout(this)
        c.orientation = LinearLayout.VERTICAL
        c.setPadding((16 * dp).toInt(), (14 * dp).toInt(), (16 * dp).toInt(), (14 * dp).toInt())
        c.background = bg(0xFF1B1B3A.toInt(), 18f)
        val lp = LinearLayout.LayoutParams(-1, -2)
        lp.topMargin = (14 * dp).toInt()
        c.layoutParams = lp
        return c
    }

    private fun button(t: String, accent: Boolean, a: () -> Unit): Button {
        val b = Button(this)
        b.text = t
        b.isAllCaps = false
        b.textSize = 15f
        b.setTextColor(if (accent) 0xFF14142E.toInt() else Color.WHITE)
        b.background = bg(if (accent) 0xFFFFD24A.toInt() else 0xFF2D2D55.toInt(), 14f)
        b.setOnClickListener { a() }
        val lp = LinearLayout.LayoutParams(-1, (50 * dp).toInt())
        lp.topMargin = (10 * dp).toInt()
        b.layoutParams = lp
        return b
    }

    override fun onCreate(s: Bundle?) {
        super.onCreate(s)
        dp = resources.displayMetrics.density
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
        val root = LinearLayout(this)
        root.orientation = LinearLayout.VERTICAL
        root.setPadding((20 * dp).toInt(), (48 * dp).toInt(), (20 * dp).toInt(), (24 * dp).toInt())
        root.setBackgroundColor(0xFF0E0E24.toInt())

        root.addView(text("🎲 Dice Bot", 30f, Color.WHITE, true))
        root.addView(text("Suma de 4 dados · 3 rondas · lo más rápido posible", 14f, 0xFFB8BCD6.toInt()))

        val c1 = card()
        c1.addView(text("ESTADO", 12f, 0xFFFFD24A.toInt(), true))
        tvAcc = text("", 16f, Color.WHITE)
        tvCap = text("", 16f, Color.WHITE)
        c1.addView(tvAcc)
        c1.addView(tvCap)
        c1.addView(button("1 · Activar accesibilidad", false) {
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        })
        c1.addView(button("2 · Iniciar captura de pantalla", true) {
            val m = getSystemService(MediaProjectionManager::class.java)
            startActivityForResult(m.createScreenCaptureIntent(), 1)
        })
        root.addView(c1)

        val c2 = card()
        c2.addView(text("CÓMO USARLO", 12f, 0xFFFFD24A.toInt(), true))
        c2.addView(text(
            "1. Abre el juego (prueba antes en «Modo práctica»).\n" +
                "2. Pulsa ▶ en el panel flotante de arriba.\n" +
                "3. Pulsa Start en el juego y no toques nada más.\n" +
                "El bot lee los dados solo cuando están quietos y escribe la suma. Termina tras 3 rondas.",
            14f, 0xFFD6D9EE.toInt()
        ))
        root.addView(c2)

        val c3 = card()
        c3.addView(text("ÚLTIMA PARTIDA", 12f, 0xFFFFD24A.toInt(), true))
        tvLast = text("", 15f, Color.WHITE)
        c3.addView(tvLast)
        root.addView(c3)

        val sv = ScrollView(this)
        sv.addView(root)
        setContentView(sv)
    }

    override fun onActivityResult(req: Int, res: Int, data: Intent?) {
        super.onActivityResult(req, res, data)
        if (req == 1 && res == RESULT_OK && data != null) {
            val i = Intent(this, CaptureService::class.java)
            i.putExtra("code", res)
            i.putExtra("data", data)
            startForegroundService(i)
        }
        tvAcc.postDelayed({ refresh() }, 800)
    }

    override fun onResume() {
        super.onResume()
        refresh()
    }

    private fun refresh() {
        tvAcc.text = (if (Shared.botService != null) "✅ " else "⬜ ") + "Accesibilidad"
        tvCap.text = (if (Shared.captureOn) "✅ " else "⬜ ") + "Captura de pantalla"
        val sm = Shared.sums
        tvLast.text = if (Shared.summary.isEmpty()) "Aún no hay partidas." else
            Shared.summary + "\nSumas: " + sm.joinToString(" · ") + "\nLatencia lectura→toque: " +
                Shared.lats.joinToString(" · ") { it.toString() + " ms" }
    }
}
EOF_6
mkdir -p $(dirname app/src/main/java/com/bot/dados/Shared.kt)
cat > app/src/main/java/com/bot/dados/Shared.kt <<'EOF_7'
package com.bot.dados

// Frame: solo contiene las filas y0..y1 de la pantalla (ahorra tiempo de copia).
class Frame(val w: Int, val h: Int, val y0: Int, val y1: Int, val px: IntArray, val scale: Float, val time: Long)

object Shared {
    @Volatile var frame: Frame? = null
    @Volatile var captureOn = false
    @Volatile var calibrated = false
    @Volatile var botService: BotService? = null
    @Volatile var state = "Listo"
    @Volatile var stateColor = 0xFFFFD24A.toInt()
    @Volatile var dice = IntArray(0)
    @Volatile var sum = 0
    @Volatile var sums = IntArray(3)
    @Volatile var lats = IntArray(3)
    @Volatile var summary = ""
    @Volatile var onChange: (() -> Unit)? = null
}
EOF_7
mkdir -p $(dirname app/src/main/res/values/strings.xml)
cat > app/src/main/res/values/strings.xml <<'EOF_8'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="desc">Permite que Dice Bot pulse el teclado del juego por ti.</string>
</resources>
EOF_8
mkdir -p $(dirname app/src/main/res/xml/accessibility_config.xml)
cat > app/src/main/res/xml/accessibility_config.xml <<'EOF_9'
<?xml version="1.0" encoding="utf-8"?>
<accessibility-service xmlns:android="http://schemas.android.com/apk/res/android"
    android:accessibilityEventTypes="typeWindowStateChanged"
    android:accessibilityFeedbackType="feedbackGeneric"
    android:canPerformGestures="true"
    android:description="@string/desc"
    android:notificationTimeout="100" />
EOF_9
mkdir -p $(dirname build.gradle.kts)
cat > build.gradle.kts <<'EOF_10'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOF_10
mkdir -p $(dirname gradle.properties)
cat > gradle.properties <<'EOF_11'
org.gradle.jvmargs=-Xmx2g
EOF_11
mkdir -p $(dirname settings.gradle.kts)
cat > settings.gradle.kts <<'EOF_12'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "DiceBot"
include(":app")
EOF_12
