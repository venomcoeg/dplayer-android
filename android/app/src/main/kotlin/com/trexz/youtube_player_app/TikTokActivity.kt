package com.trexz.youtube_player_app

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.PopupMenu
import android.widget.ProgressBar
import android.widget.TextView

/**
 * Halaman TikTok terisolasi: WebView penuh layar dengan pembersih feed
 * (clean_tiktok.js) dan tombol melayang untuk Refresh / Auto-Skip / Login.
 */
class TikTokActivity : Activity() {

    companion object {
        private const val HOME_URL = "https://www.tiktok.com/"
        private const val LOGIN_URL = "https://www.tiktok.com/login"
        private const val PREFS_NAME = "dtiktub_prefs"
        private const val KEY_AUTO_SKIP = "auto_skip_ads"
        private const val MENU_REFRESH = 1
        private const val MENU_TOGGLE_AUTO_SKIP = 2
        private const val MENU_LOGIN = 3
        // Desktop Chrome UA standar (tanpa penanda "wv"/WebView dan tanpa
        // "Mobile"): TikTok versi desktop tidak memicu overlay
        // "Get the full app experience" / "Open TikTok" seperti versi mobile.
        private const val FALLBACK_DESKTOP_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar
    private lateinit var floatingButton: TextView
    private var autoSkipAds: Boolean = true
    private var cleanScript: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        autoSkipAds = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_AUTO_SKIP, true)

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        webView = buildWebView()
        root.addView(
            webView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )

        progressBar = ProgressBar(
            this,
            null,
            android.R.attr.progressBarStyleHorizontal
        ).apply {
            max = 100
            progressTintList = ColorStateList.valueOf(Color.parseColor("#FE2C55"))
            progressBackgroundTintList = ColorStateList.valueOf(Color.parseColor("#33FFFFFF"))
            visibility = View.VISIBLE
        }
        root.addView(
            progressBar,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                dp(3)
            ).apply {
                gravity = Gravity.TOP
            }
        )

        floatingButton = buildFloatingButton()
        root.addView(
            floatingButton,
            FrameLayout.LayoutParams(dp(46), dp(46)).apply {
                gravity = Gravity.TOP or Gravity.END
                topMargin = dp(38)
                rightMargin = dp(12)
            }
        )

        setContentView(root)
        applyImmersiveMode()

        if (savedInstanceState != null) {
            webView.restoreState(savedInstanceState)
        } else {
            webView.loadUrl(HOME_URL)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun buildWebView(): WebView {
        val wv = WebView(this)
        wv.setBackgroundColor(Color.BLACK)
        wv.settings.apply {
            javaScriptEnabled = true
            // Dibutuhkan agar skrip pembersih & penyimpanan TikTok tetap jalan
            // di dalam WebView (localStorage/IndexedDB).
            domStorageEnabled = true
            @Suppress("DEPRECATION")
            databaseEnabled = true
            mediaPlaybackRequiresUserGesture = false
            cacheMode = WebSettings.LOAD_DEFAULT
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            userAgentString = desktopUserAgent()
        }

        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            setAcceptThirdPartyCookies(wv, true)
        }

        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean = handleUrl(request?.url?.toString())

            @Suppress("DEPRECATION")
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                url: String?
            ): Boolean = handleUrl(url)

            // Injeksi paling awal: sebelum parser selesai, agar pengamat DOM
            // sudah aktif begitu body terbentuk dan overlay belum sempat muncul.
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                injectCleanScript()
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                injectCleanScript()
                CookieManager.getInstance().flush()
            }

            override fun doUpdateVisitedHistory(
                view: WebView?,
                url: String?,
                isReload: Boolean
            ) {
                super.doUpdateVisitedHistory(view, url, isReload)
                injectCleanScript()
            }
        }

        wv.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                super.onProgressChanged(view, newProgress)
                progressBar.progress = newProgress
                progressBar.visibility =
                    if (newProgress >= 100) View.GONE else View.VISIBLE
                // Injeksi ulang di tengah pemuatan (progress >= 30) supaya
                // skrip aktif sebelum halaman selesai dan overlay sempat terkunci.
                if (newProgress >= 30) injectCleanScript()
            }
        }
        return wv
    }

    /**
     * Desktop Chrome UA standar: memakai UA default perangkat bila sudah
     * Desktop, atau [FALLBACK_DESKTOP_UA] bila UA default bertanda "Mobile".
     */
    private fun desktopUserAgent(): String {
        val default = WebSettings.getDefaultUserAgent(this)
        return if (!default.isNullOrEmpty() && !default.contains(" Mobile ")) {
            default.replace("; wv", "")
        } else {
            FALLBACK_DESKTOP_UA
        }
    }

    private fun buildFloatingButton(): TextView {
        return TextView(this).apply {
            text = "⋮"
            setTextColor(Color.WHITE)
            textSize = 22f
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#99000000"))
                setStroke(dp(1), Color.parseColor("#40FFFFFF"))
            }
            elevation = dp(6).toFloat()
            contentDescription = "Menu TikTok"
            setOnClickListener { showFloatingMenu(it) }
        }
    }

    private fun showFloatingMenu(anchor: View) {
        val popup = PopupMenu(this, anchor)
        popup.menu.add(0, MENU_REFRESH, 0, "Refresh Feed")
        popup.menu.add(
            0,
            MENU_TOGGLE_AUTO_SKIP,
            1,
            if (autoSkipAds) "Auto-Skip Iklan: ON" else "Auto-Skip Iklan: OFF"
        )
        popup.menu.add(0, MENU_LOGIN, 2, "Login TikTok")
        popup.setOnMenuItemClickListener { item ->
            when (item.itemId) {
                MENU_REFRESH -> {
                    webView.reload()
                    true
                }
                MENU_TOGGLE_AUTO_SKIP -> {
                    autoSkipAds = !autoSkipAds
                    getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit()
                        .putBoolean(KEY_AUTO_SKIP, autoSkipAds)
                        .apply()
                    webView.evaluateJavascript(
                        "window.__dTikTubAutoSkip = $autoSkipAds;" +
                            "if (window.__dTikTubRescan) window.__dTikTubRescan();",
                        null
                    )
                    true
                }
                MENU_LOGIN -> {
                    CookieManager.getInstance().setAcceptCookie(true)
                    webView.loadUrl(LOGIN_URL)
                    true
                }
                else -> false
            }
        }
        popup.show()
    }

    /**
     * Izinkan hanya navigasi http/https (dan about:blank internal).
     * Semua skema non-http/https — termasuk snssdk*, tiktok://, intent://,
     * market:// — diblokir agar tidak membuka aplikasi luar.
     */
    private fun handleUrl(url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        val lower = url.lowercase()
        if (lower == "about:blank") return false
        if (shouldBlockExternalUrl(lower)) return true
        return !(lower.startsWith("http://") || lower.startsWith("https://"))
    }

    private fun shouldBlockExternalUrl(lowerUrl: String): Boolean {
        return lowerUrl.startsWith("snssdk") ||
            lowerUrl.contains("snssdk") ||
            lowerUrl.startsWith("tiktok://") ||
            lowerUrl.startsWith("intent://") ||
            lowerUrl.contains("play.google.com") ||
            lowerUrl.startsWith("market://")
    }

    private fun injectCleanScript() {
        if (cleanScript == null) {
            cleanScript = try {
                assets.open("clean_tiktok.js").bufferedReader().use { it.readText() }
            } catch (e: Exception) {
                return
            }
        }
        val js = "window.__dTikTubAutoSkip = $autoSkipAds;\n$cleanScript"
        webView.evaluateJavascript(js, null)
    }

    private fun applyImmersiveMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.let { controller ->
                controller.hide(
                    WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
                )
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_FULLSCREEN
                )
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyImmersiveMode()
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveMode()
        webView.onResume()
    }

    override fun onPause() {
        CookieManager.getInstance().flush()
        webView.onPause()
        super.onPause()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        webView.saveState(outState)
    }

    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        if (webView.canGoBack()) {
            webView.goBack()
        } else {
            // Riwayat WebView sudah di awal: kembali ke HomeHubActivity.
            startActivity(
                Intent(this, HomeHubActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
            )
            finish()
        }
    }

    override fun onDestroy() {
        try {
            CookieManager.getInstance().flush()
            webView.stopLoading()
            webView.loadUrl("about:blank")
            webView.removeAllViews()
            webView.destroy()
        } catch (_: Exception) {
            // WebView sudah dilepas.
        }
        super.onDestroy()
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
