mkdir -p $(dirname app/src/main/java/com/bot/dados/DiceBot.kt)
cat > app/src/main/java/com/bot/dados/DiceBot.kt <<'EOF_4'
package com.bot.dados

import android.os.SystemClock
import kotlin.math.abs

object DiceBot {
    @Volatile var running = false
    @Volatile var stop = false
    private const val GAP = 45L

    private fun now() = SystemClock.uptimeMillis()
    private fun ping() { Shared.onChange?.invoke() }

    private fun status(s: String, color: Int) {
        Shared.state = s
        Shared.stateColor = color
        ping()
    }

    private fun near(a: List<Box>, b: List<Box>): Boolean {
        for (i in 0 until 4) if (abs(a[i].x0 - b[i].x0) > 3 || abs(a[i].y0 - b[i].y0) > 3) return false
        return true
    }

    fun start(svc: BotService) {
        if (running) return
        running = true
        stop = false
        Shared.sums = IntArray(3)
        Shared.lats = IntArray(3)
        Shared.dice = IntArray(0)
        Shared.sum = 0
        Shared.calibrated = false
        Thread {
            val msg: String = try { go(svc) } catch (e: Exception) { "Error: " + e.message }
            running = false
            Shared.summary = msg
            status(msg, 0xFF9CA3AF.toInt())
        }.start()
    }

    // Escribe la suma con un único gesto (toques escalonados). retry = borrar antes.
    private fun send(svc: BotService, k: Keys, scale: Float, sum: Int, retry: Boolean) {
        val ds = sum.toString()
        val extra = if (retry) 3 else 0
        val xs = FloatArray(ds.length + extra)
        val ys = FloatArray(ds.length + extra)
        var i = 0
        for (j in 0 until extra) { xs[i] = k.x[10] * scale; ys[i] = k.y[10] * scale; i++ }
        for (ch in ds) {
            val d = ch - '0'
            xs[i] = k.x[d] * scale
            ys[i] = k.y[d] * scale
            i++
        }
        svc.tapSeq(xs, ys, GAP)
    }

    private fun go(svc: BotService): String {
        var keys: Keys? = null
        var answered = 0
        var answering = false
        var lastF: Frame? = null
        var cBoxes: List<Box>? = null
        var cPips: IntArray? = null
        var cTime = 0L
        var lock: List<Box>? = null
        var stable = 0
        var tAns = 0L
        var retries = 0
        var curSum = 0
        var curScale = 1f
        val tStart = now()
        status("Buscando teclado", 0xFFFFD24A.toInt())
        while (!stop && now() - tStart < 120000) {
            val f = Shared.frame
            if (f == null) { Thread.sleep(1); continue }
            if (f !== lastF) {
                lastF = f
                if (keys == null) {
                    keys = DiceVision.findKeys(f)
                    if (keys != null) {
                        Shared.calibrated = true
                        status("Esperando dados", 0xFFFFD24A.toInt())
                    }
                }
                if (answering) {
                    // tras contestar: esperar a que los dados se muevan (nuevo lanzamiento)
                    val lk = lock
                    if (lk != null && !DiceVision.staticAt(f, lk)) {
                        answering = false
                        cBoxes = null
                        stable = 0
                        status("Dados rodando", 0xFF9CA3AF.toInt())
                    }
                } else {
                    val d = DiceVision.findDice(f)
                    var pv: IntArray? = null
                    if (d != null) {
                        val p = IntArray(4) { DiceVision.pips(f, d[it]) }
                        if (p.all { it in 1..6 }) pv = p
                    }
                    if (d == null || pv == null) {
                        // dados en movimiento: nunca se leen
                        cBoxes = null
                        stable = 0
                    } else {
                        val cb = cBoxes
                        val cp = cPips
                        stable = if (cb != null && cp != null && near(cb, d) && cp.contentEquals(pv)) stable + 1 else 1
                        cBoxes = d
                        cPips = pv
                        cTime = f.time
                    }
                }
            }
            val k = keys
            if (!answering) {
                val pp = cPips
                if (cBoxes != null && pp != null && k != null && (stable >= 2 || now() - cTime >= 40)) {
                    lock = cBoxes
                    curSum = pp.sum()
                    curScale = f.scale
                    send(svc, k, curScale, curSum, false)
                    val t = now()
                    Shared.dice = pp
                    Shared.sum = curSum
                    Shared.sums[answered] = curSum
                    Shared.lats[answered] = (t - cTime).toInt()
                    answered++
                    answering = true
                    tAns = t
                    retries = 0
                    cBoxes = null
                    stable = 0
                    status("Escribiendo " + curSum, 0xFF4ADE80.toInt())
                    if (answered >= 3) return "Hecho: 3 rondas completadas"
                    continue
                }
            } else if (now() - tAns > 2500 && k != null) {
                if (retries >= 2) return "Atascado en la ronda $answered"
                retries++
                send(svc, k, curScale, curSum, true)
                tAns = now()
                status("Reintentando " + curSum, 0xFFF87171.toInt())
            }
            Thread.sleep(1)
        }
        return if (stop) "Parado" else "Tiempo agotado"
    }
}
EOF_4
mkdir -p $(dirname app/src/main/java/com/bot/dados/DiceVision.kt)
cat > app/src/main/java/com/bot/dados/DiceVision.kt <<'EOF_5'
package com.bot.dados

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

class Box(val x0: Int, val y0: Int, val x1: Int, val y1: Int, val area: Int) {
    val w get() = x1 - x0
    val h get() = y1 - y0
    val cx get() = (x0 + x1) / 2f
    val cy get() = (y0 + y1) / 2f
}

// Centros de las teclas en píxeles del frame: índices 0-9 = dígitos, 10 = borrar.
class Keys(val x: FloatArray, val y: FloatArray)

object DiceVision {
    // Componentes conexas (4 vecinos) sobre una máscara local de w x rows.
    private fun comps(m: BooleanArray, w: Int, rows: Int): List<Box> {
        val out = ArrayList<Box>()
        val st = IntArray(w * rows)
        for (sy in 0 until rows) for (sx in 0 until w) {
            val s = sy * w + sx
            if (!m[s]) continue
            var sp = 0
            st[sp++] = s
            m[s] = false
            var x0 = sx; var x1 = sx; var y0 = sy; var y1 = sy; var a = 0
            while (sp > 0) {
                val p = st[--sp]
                val x = p % w
                val y = p / w
                a++
                if (x < x0) x0 = x
                if (x > x1) x1 = x
                if (y < y0) y0 = y
                if (y > y1) y1 = y
                if (x > 0 && m[p - 1]) { m[p - 1] = false; st[sp++] = p - 1 }
                if (x < w - 1 && m[p + 1]) { m[p + 1] = false; st[sp++] = p + 1 }
                if (y > 0 && m[p - w]) { m[p - w] = false; st[sp++] = p - w }
                if (y < rows - 1 && m[p + w]) { m[p + w] = false; st[sp++] = p + w }
            }
            out.add(Box(x0, y0, x1 + 1, y1 + 1, a))
        }
        return out
    }

    // Devuelve los 4 dados [arriba-izq, arriba-der, abajo-izq, abajo-der] SOLO si
    // están quietos y de cara: 4 cuadrados casi idénticos, alineados en 2x2.
    // Durante el lanzamiento (giro, solape, distinto tamaño) devuelve null.
    fun findDice(f: Frame): List<Box>? {
        val w = f.w
        val ya = (f.h * 0.22).toInt()
        val yb = (f.h * 0.64).toInt()
        val rows = yb - ya
        val m = BooleanArray(w * rows)
        for (y in 0 until rows) {
            val base = (ya + y - f.y0) * w
            for (x in 0 until w) {
                val c = f.px[base + x]
                if (min(min((c shr 16) and 255, (c shr 8) and 255), c and 255) > 200) m[y * w + x] = true
            }
        }
        val lo = (w * 0.12f).toInt()
        val hi = (w * 0.3f).toInt()
        val d = comps(m, w, rows)
            .filter { it.w in lo..hi && it.h in lo..hi }
            .map { Box(it.x0, it.y0 + ya, it.x1, it.y1 + ya, it.area) }
        if (d.size != 4) return null
        val s = d.sortedBy { it.cy }
        val g = s.subList(0, 2).sortedBy { it.cx } + s.subList(2, 4).sortedBy { it.cx }
        val ws = g.map { it.w }
        val hs = g.map { it.h }
        if (ws.max() - ws.min() > w * 0.0125f) return null
        if (hs.max() - hs.min() > w * 0.0145f) return null
        for (b in g) {
            val r = b.w.toFloat() / b.h
            if (r < 0.88f || r > 1.14f) return null
            if (b.area < 0.6f * b.w * b.h) return null
        }
        val tol = w * 0.02f
        if (abs(g[0].cy - g[1].cy) > tol || abs(g[2].cy - g[3].cy) > tol) return null
        if (abs(g[0].cx - g[2].cx) > tol || abs(g[1].cx - g[3].cx) > tol) return null
        return g
    }

    // ¿Siguen los 4 dados exactamente donde estaban? Ignora todo lo demás de la pantalla
    // (por ejemplo, el número tecleado). Falso en cuanto empieza un nuevo lanzamiento.
    fun staticAt(f: Frame, g: List<Box>): Boolean {
        for (b in g) {
            val ix = (b.w * 0.06f).toInt()
            val iy = (b.h * 0.06f).toInt()
            var bright = 0
            var tot = 0
            for (y in b.y0 + iy until b.y1 - iy) {
                val base = (y - f.y0) * f.w
                for (x in b.x0 + ix until b.x1 - ix) {
                    tot++
                    if (isBright(f.px[base + x])) bright++
                }
            }
            if (tot == 0 || bright < 0.6f * tot) return false
            var rb = 0
            var rt = 0
            for (k in 1..3) {
                for (x in b.x0 until b.x1) {
                    rt += 2
                    if (isBright(f.px[(b.y0 - k - f.y0) * f.w + x])) rb++
                    if (isBright(f.px[(b.y1 - 1 + k - f.y0) * f.w + x])) rb++
                }
                for (y in b.y0 until b.y1) {
                    rt += 2
                    if (isBright(f.px[(y - f.y0) * f.w + b.x0 - k])) rb++
                    if (isBright(f.px[(y - f.y0) * f.w + b.x1 - 1 + k])) rb++
                }
            }
            if (rb > 0.12f * rt) return false
        }
        return true
    }

    private fun isBright(c: Int): Boolean =
        min(min((c shr 16) and 255, (c shr 8) and 255), c and 255) > 200

    // Cuenta los puntos (pips) oscuros dentro de la cara. 0 = lectura no válida.
    fun pips(f: Frame, b: Box): Int {
        val ix = (b.w * 0.12f).toInt()
        val iy = (b.h * 0.12f).toInt()
        val x0 = b.x0 + ix; val x1 = b.x1 - ix
        val y0 = b.y0 + iy; val y1 = b.y1 - iy
        val rw = x1 - x0
        val rh = y1 - y0
        if (rw <= 4 || rh <= 4) return 0
        val m = BooleanArray(rw * rh)
        for (y in 0 until rh) {
            val base = (y0 + y - f.y0) * f.w + x0
            for (x in 0 until rw) {
                val c = f.px[base + x]
                if (max(max((c shr 16) and 255, (c shr 8) and 255), c and 255) < 110) m[y * rw + x] = true
            }
        }
        val minA = 0.01f * b.w * b.h
        val maxA = 0.08f * b.w * b.h
        var n = 0
        for (c in comps(m, rw, rh)) {
            if (c.area >= minA) {
                if (c.area > maxA) return 0
                n++
            }
        }
        return n
    }

    private fun dif(a: Int, b: Int): Int =
        abs(((a shr 16) and 255) - ((b shr 16) and 255)) +
            abs(((a shr 8) and 255) - ((b shr 8) and 255)) +
            abs((a and 255) - (b and 255))

    // Localiza el teclado 3x4. Necesita un frame con las filas bajas (calibración).
    fun findKeys(f: Frame): Keys? {
        val w = f.w
        val ya = (f.h * 0.60).toInt()
        val yb = (f.h * 0.95).toInt()
        if (f.y0 > ya || f.y1 < yb) return null
        val bg = f.px[((f.h * 0.75).toInt() - f.y0) * w + 3]
        val rows = yb - ya
        val m = BooleanArray(w * rows)
        for (y in 0 until rows) {
            val base = (ya + y - f.y0) * w
            for (x in 0 until w) if (dif(f.px[base + x], bg) > 25) m[y * w + x] = true
        }
        val cs = comps(m, w, rows).filter { it.w > w * 0.2f && it.h > w * 0.08f }
        if (cs.size < 9) return null
        val mw = cs.map { it.w }.sorted()[cs.size / 2]
        val ks = cs.filter { abs(it.w - mw) < mw * 0.2f }
        if (ks.size < 9) return null
        val rl = ArrayList<MutableList<Box>>()
        for (b in ks.sortedBy { it.cy }) {
            if (rl.isEmpty() || abs(b.cy - rl.last().first().cy) > b.h * 0.5f) rl.add(mutableListOf(b)) else rl.last().add(b)
        }
        if (rl.size < 3) return null
        for (i in 0..2) if (rl[i].size != 3) return null
        val r = rl.take(3).map { row -> row.sortedBy { it.cx } }
        val kx = FloatArray(11)
        val ky = FloatArray(11)
        for (i in 0..2) for (j in 0..2) {
            val d = 3 * i + j + 1
            kx[d] = r[i][j].cx
            ky[d] = r[i][j].cy + ya
        }
        val pitch = (ky[7] - ky[1]) / 2f
        kx[0] = kx[8]; ky[0] = ky[8] + pitch
        kx[10] = kx[9]; ky[10] = ky[0]
        return Keys(kx, ky)
    }
}
EOF_5
