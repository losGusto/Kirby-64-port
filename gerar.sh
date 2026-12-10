#!/bin/bash
# Kirby 64 (N64) para Android: app próprio com o núcleo mupen64plus_next por dentro
# (LibretroDroid). O núcleo é baixado do buildbot do libretro durante a compilação.
set -e
rm -rf app
PKG_DIR=app/src/main/java/com/gusto/kirby64
JNI_DIR=app/src/main/jniLibs/arm64-v8a
mkdir -p "$PKG_DIR" "$JNI_DIR"

# ---- núcleo do Nintendo 64 ----
CORE=mupen64plus_next_gles3_libretro_android.so
curl -fL --retry 3 -o /tmp/core.zip "https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/$CORE.zip" \
  || { echo "ERRO: não consegui baixar o núcleo $CORE"; exit 1; }
unzip -o /tmp/core.zip -d /tmp/core
cp "/tmp/core/$CORE" "$JNI_DIR/lib$CORE"

cat > settings.gradle <<'EOF'
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        maven { url 'https://jitpack.io' }
    }
}
rootProject.name = "Kirby64"
include ':app'
EOF

cat > build.gradle <<'EOF'
plugins {
    id 'com.android.application' version '8.5.2' apply false
    id 'org.jetbrains.kotlin.android' version '2.0.20' apply false
}
EOF

cat > gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx3g -Dfile.encoding=UTF-8
android.useAndroidX=true
android.nonTransitiveRClass=true
EOF

cat > app/build.gradle <<'EOF'
plugins {
    id 'com.android.application'
    id 'org.jetbrains.kotlin.android'
}

android {
    namespace 'com.gusto.kirby64'
    compileSdk 34

    defaultConfig {
        applicationId 'com.gusto.kirby64'
        minSdk 24
        targetSdk 34
        versionCode 1
        versionName '1.0'
        ndk { abiFilters 'arm64-v8a' }
    }
    packaging {
        jniLibs { useLegacyPackaging = true }
    }
    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = '17'
    }
}

dependencies {
    implementation 'com.github.Swordfish90:LibretroDroid:0.13.0'
    implementation 'androidx.activity:activity-ktx:1.9.1'
    implementation 'androidx.lifecycle:lifecycle-runtime-ktx:2.8.4'
    implementation 'org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1'
}
EOF

cat > app/src/main/AndroidManifest.xml <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application
        android:label="Kirby 64"
        android:theme="@android:style/Theme.Material.NoActionBar"
        android:allowBackup="false"
        android:extractNativeLibs="true">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:screenOrientation="portrait"
            android:configChanges="orientation|screenSize|keyboardHidden">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

cat > "$PKG_DIR/MainActivity.kt" <<'EOF'
package com.gusto.kirby64

import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import com.swordfish.libretrodroid.GLRetroView
import com.swordfish.libretrodroid.GLRetroViewData
import java.io.File
import kotlin.math.hypot
import kotlin.math.min

// ------------------------------------------------------------------
// Mapa dos botões do N64 -> teclas Android (a LibretroDroid converte
// para o RetroPad, e o núcleo mupen64plus_next converte para o N64).
// Se algum botão sair trocado no teste, é só mudar aqui.
// ------------------------------------------------------------------
object Map64 {
    const val A = KeyEvent.KEYCODE_BUTTON_A
    const val B = KeyEvent.KEYCODE_BUTTON_X
    const val Z = KeyEvent.KEYCODE_BUTTON_L2
    const val L = KeyEvent.KEYCODE_BUTTON_L1
    const val R = KeyEvent.KEYCODE_BUTTON_R1
    const val START = KeyEvent.KEYCODE_BUTTON_START
}

class PadButton(
    ctx: Context,
    private val label: String,
    private val fill: Int,
    private val textColor: Int,
    private val onDown: () -> Unit,
    private val onUp: () -> Unit
) : View(ctx) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private var pressed = false

    override fun onDraw(c: Canvas) {
        val r = min(width, height) / 2f - 4f
        p.style = Paint.Style.FILL
        p.color = if (pressed) Color.WHITE else fill
        c.drawCircle(width / 2f, height / 2f, r, p)
        p.style = Paint.Style.STROKE
        p.strokeWidth = 5f
        p.color = 0xFF333333.toInt()
        c.drawCircle(width / 2f, height / 2f, r, p)
        p.style = Paint.Style.FILL
        p.color = textColor
        p.textAlign = Paint.Align.CENTER
        p.textSize = r * 0.8f
        p.isFakeBoldText = true
        c.drawText(label, width / 2f, height / 2f + p.textSize * 0.35f, p)
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { pressed = true; onDown(); invalidate() }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { pressed = false; onUp(); invalidate() }
        }
        return true
    }
}

class AnalogStick(ctx: Context, private val onMove: (Float, Float) -> Unit) : View(ctx) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private var kx = 0f
    private var ky = 0f

    override fun onDraw(c: Canvas) {
        val cx = width / 2f
        val cy = height / 2f
        val r = min(width, height) / 2f - 6f
        p.style = Paint.Style.FILL
        p.color = 0x55CC2222
        c.drawCircle(cx, cy, r, p)
        p.style = Paint.Style.STROKE
        p.strokeWidth = 6f
        p.color = 0xFF881111.toInt()
        c.drawCircle(cx, cy, r, p)
        p.style = Paint.Style.FILL
        p.color = 0xFFE03030.toInt()
        c.drawCircle(cx + kx * r * 0.6f, cy + ky * r * 0.6f, r * 0.38f, p)
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                val r = min(width, height) / 2f
                var dx = (e.x - width / 2f) / r
                var dy = (e.y - height / 2f) / r
                val len = hypot(dx, dy)
                if (len > 1f) { dx /= len; dy /= len }
                kx = dx; ky = dy
                onMove(kx, ky)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                kx = 0f; ky = 0f
                onMove(0f, 0f)
            }
        }
        invalidate()
        return true
    }
}

class MainActivity : ComponentActivity() {
    private lateinit var status: TextView
    private lateinit var playBtn: Button
    private var retro: GLRetroView? = null

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    private fun romFile() = File(filesDir, "rom.z64")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showMenu()
    }

    private fun showMenu() {
        val root = LinearLayout(this)
        root.orientation = LinearLayout.VERTICAL
        root.gravity = Gravity.CENTER
        root.setBackgroundColor(0xFFFFD6E8.toInt())
        root.setPadding(dp(32), dp(32), dp(32), dp(32))

        val title = TextView(this)
        title.text = "Kirby 64"
        title.textSize = 34f
        title.setTextColor(0xFFD6336C.toInt())
        title.gravity = Gravity.CENTER
        root.addView(title)

        status = TextView(this)
        status.gravity = Gravity.CENTER
        status.setPadding(0, dp(16), 0, dp(24))
        root.addView(status)

        val pick = Button(this)
        pick.text = "Escolher a ROM (.z64)"
        pick.setOnClickListener {
            val i = Intent(Intent.ACTION_OPEN_DOCUMENT)
            i.addCategory(Intent.CATEGORY_OPENABLE)
            i.type = "*/*"
            startActivityForResult(i, 1)
        }
        root.addView(pick)

        playBtn = Button(this)
        playBtn.text = "JOGAR"
        playBtn.setOnClickListener { startGame() }
        root.addView(playBtn)

        setContentView(root)
        refreshStatus()
    }

    private fun refreshStatus() {
        val f = romFile()
        if (f.exists()) status.text = "ROM pronta (${f.length() / 1024 / 1024} MB)"
        else status.text = "Escolha a ROM do Kirby 64 para começar."
        playBtn.isEnabled = f.exists()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data ?: return
        if (requestCode != 1 || resultCode != RESULT_OK) return
        status.text = "Copiando a ROM..."
        playBtn.isEnabled = false
        Thread {
            try {
                contentResolver.openInputStream(uri)!!.use { i ->
                    romFile().outputStream().use { o -> i.copyTo(o) }
                }
                runOnUiThread { refreshStatus() }
            } catch (e: Exception) {
                runOnUiThread { status.text = "Erro ao copiar: ${e.message}" }
            }
        }.start()
    }

    private fun startGame() {
        val rom = romFile()
        if (!rom.exists()) { refreshStatus(); return }
        val sys = File(filesDir, "system").apply { mkdirs() }
        val sav = File(filesDir, "saves").apply { mkdirs() }

        val data = GLRetroViewData(this).apply {
            coreFilePath = "libmupen64plus_next_gles3_libretro_android.so"
            gameFilePath = rom.absolutePath
            systemDirectory = sys.absolutePath
            savesDirectory = sav.absolutePath
        }
        val rv = GLRetroView(this, data)
        retro = rv
        lifecycle.addObserver(rv)

        val root = LinearLayout(this)
        root.orientation = LinearLayout.VERTICAL
        root.setBackgroundColor(0xFF1B1030.toInt())

        val gameH = resources.displayMetrics.widthPixels * 3 / 4
        root.addView(rv, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, gameH))

        val pad = FrameLayout(this)
        root.addView(pad, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))

        fun add(v: View, w: Int, h: Int, gravity: Int, start: Int = 0, top: Int = 0, end: Int = 0, bottom: Int = 0) {
            val lp = FrameLayout.LayoutParams(dp(w), dp(h), gravity)
            lp.setMargins(dp(start), dp(top), dp(end), dp(bottom))
            pad.addView(v, lp)
        }
        fun key(code: Int, down: Boolean) {
            rv.sendKeyEvent(if (down) KeyEvent.ACTION_DOWN else KeyEvent.ACTION_UP, code)
        }
        fun btn(label: String, fill: Int, txt: Int, code: Int) =
            PadButton(this, label, fill, txt, { key(code, true) }, { key(code, false) })
        fun cBtn(label: String, x: Float, y: Float) = PadButton(
            this, label, 0xFFF2C233.toInt(), Color.BLACK,
            { rv.sendMotionEvent(GLRetroView.MOTION_SOURCE_ANALOG_RIGHT, x, y) },
            { rv.sendMotionEvent(GLRetroView.MOTION_SOURCE_ANALOG_RIGHT, 0f, 0f) }
        )

        val gray = 0xFFB8B8C8.toInt()
        // Esquerda: analógico, L e Z
        add(AnalogStick(this) { x, y ->
            rv.sendMotionEvent(GLRetroView.MOTION_SOURCE_ANALOG_LEFT, x, y)
        }, 170, 170, Gravity.BOTTOM or Gravity.START, start = 16, bottom = 24)
        add(btn("L", gray, Color.BLACK, Map64.L), 56, 56, Gravity.TOP or Gravity.START, start = 16, top = 8)
        add(btn("Z", gray, Color.BLACK, Map64.Z), 56, 56, Gravity.TOP or Gravity.START, start = 84, top = 8)
        // Direita: R, C em losango, A e B
        add(btn("R", gray, Color.BLACK, Map64.R), 56, 56, Gravity.TOP or Gravity.END, end = 16, top = 8)
        val cxEnd = 90
        val cy = 130
        val off = 46
        val cs = 44
        add(cBtn("▲", 0f, -1f), cs, cs, Gravity.TOP or Gravity.END, end = cxEnd - cs / 2, top = cy - off - cs / 2)
        add(cBtn("▼", 0f, 1f), cs, cs, Gravity.TOP or Gravity.END, end = cxEnd - cs / 2, top = cy + off - cs / 2)
        add(cBtn("◀", -1f, 0f), cs, cs, Gravity.TOP or Gravity.END, end = cxEnd + off - cs / 2, top = cy - cs / 2)
        add(cBtn("▶", 1f, 0f), cs, cs, Gravity.TOP or Gravity.END, end = cxEnd - off - cs / 2, top = cy - cs / 2)
        add(btn("A", 0xFF2D6CDF.toInt(), Color.WHITE, Map64.A), 64, 64, Gravity.BOTTOM or Gravity.END, end = 20, bottom = 60)
        add(btn("B", 0xFF2FA84F.toInt(), Color.WHITE, Map64.B), 64, 64, Gravity.BOTTOM or Gravity.END, end = 94, bottom = 28)
        add(btn("START", 0xFFD93030.toInt(), Color.WHITE, Map64.START), 60, 60, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL, bottom = 16)

        setContentView(root)
    }
}
EOF

echo "Projeto gerado."
