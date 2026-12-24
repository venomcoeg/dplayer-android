package com.trexz.youtube_player_app

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * dTikTub launcher hub: satu halaman gelap dengan dua tombol kartu besar.
 * YouTube membuka FlutterActivity (dPlayer) yang sudah ada, sedangkan TikTok
 * membuka WebView bersih yang terisolasi di TikTokActivity.
 */
class HomeHubActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = Color.BLACK
        window.navigationBarColor = Color.BLACK
        setContentView(buildContent())
    }

    private fun buildContent(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.BLACK)
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }

        val logo = ImageView(this).apply {
            setImageResource(R.mipmap.ic_launcher_round)
            contentDescription = "dTikTub"
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        root.addView(
            logo,
            LinearLayout.LayoutParams(dp(92), dp(92)).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                bottomMargin = dp(14)
            }
        )

        val title = TextView(this).apply {
            text = "dTikTub"
            setTextColor(Color.WHITE)
            textSize = 36f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER_HORIZONTAL
        }
        root.addView(
            title,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        )

        val subtitle = TextView(this).apply {
            text = "Pilih Mau Nonton Apa"
            setTextColor(Color.parseColor("#99FFFFFF"))
            textSize = 14f
            gravity = Gravity.CENTER_HORIZONTAL
        }
        root.addView(
            subtitle,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(8)
                bottomMargin = dp(36)
            }
        )

        root.addView(
            buildCard(
                icon = "▶",
                title = "YouTube",
                subtitle = "dPlayer • Video & Musik",
                accent = Color.parseColor("#FF0033"),
                cardTop = Color.parseColor("#1A080C"),
                cardBottom = Color.parseColor("#0B0B0E")
            ) {
                startActivity(Intent(this@HomeHubActivity, MainActivity::class.java))
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(148)
            )
        )

        root.addView(
            buildCard(
                icon = "♪",
                title = "TikTok",
                subtitle = "dTok • Feed bersih tanpa iklan",
                accent = Color.parseColor("#00F2EA"),
                cardTop = Color.parseColor("#071A1C"),
                cardBottom = Color.parseColor("#0B0B0E")
            ) {
                startActivity(Intent(this@HomeHubActivity, TikTokActivity::class.java))
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(148)
            ).apply {
                topMargin = dp(18)
            }
        )

        val footer = TextView(this).apply {
            text = "dTikTub"
            setTextColor(Color.parseColor("#4DFFFFFF"))
            textSize = 11f
            gravity = Gravity.CENTER_HORIZONTAL
        }
        root.addView(
            footer,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(40)
            }
        )

        return root
    }

    private fun buildCard(
        icon: String,
        title: String,
        subtitle: String,
        accent: Int,
        cardTop: Int,
        cardBottom: Int,
        onClick: () -> Unit
    ): View {
        val card = FrameLayout(this).apply {
            isClickable = true
            isFocusable = true
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(cardTop, cardBottom)
            ).apply {
                cornerRadius = dp(24).toFloat()
                setStroke(dp(1), Color.parseColor("#26FFFFFF"))
            }
            setOnClickListener { onClick() }
        }

        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(22), dp(22), dp(22), dp(22))
        }

        val iconBox = TextView(this).apply {
            text = icon
            setTextColor(Color.WHITE)
            textSize = 28f
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(18).toFloat()
                setColor(accent)
            }
        }
        row.addView(iconBox, LinearLayout.LayoutParams(dp(56), dp(56)))

        val textColumn = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), 0, 0, 0)
        }

        textColumn.addView(
            TextView(this).apply {
                text = title
                setTextColor(Color.WHITE)
                textSize = 24f
                setTypeface(typeface, Typeface.BOLD)
            }
        )
        textColumn.addView(
            TextView(this).apply {
                text = subtitle
                setTextColor(Color.parseColor("#B3FFFFFF"))
                textSize = 13f
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(4)
            }
        )

        row.addView(
            textColumn,
            LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f
            )
        )

        card.addView(
            row,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        return card
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
