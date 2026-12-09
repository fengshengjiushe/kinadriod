package com.veradroid.mini;

import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.List;
import java.util.Map;

/**
 * Zero-latency opaque WRAP_CONTENT WindowManager overlay control panel (<20ms open/close).
 * - Caches pre-built view hierarchy (zero inflate/Drawable allocation on swipe).
 * - Opaque 1272x456 surface (4x smaller than fullscreen & zero CPU alpha-blending in HWC).
 * - Zero synchronous PackageManager Binder IPC on open (lazy only on Uninstall tap).
 * - Diff-checked UI updates prevent redundant second full-panel EPD refreshes.
 */
final class QuickPanelOverlay {
    private static WindowManager wm;
    private static LinearLayout cachedCard;
    private static WindowManager.LayoutParams cachedLp;
    private static boolean showing = false;
    private static Context appCtx;
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

    private static TextView txtInfo;
    private static FlatUi.FlatProgressBar lightBar;
    private static TextView btnLightToggle;
    private static LinearLayout rowWarmth;
    private static FlatUi.FlatProgressBar warmthBar;
    private static TextView btnWarmthToggle;
    private static TextView btnWifi;
    private static TextView btnBt;
    private static TextView btnAnim;
    private static TextView btnClear;
    private static TextView btnFast;
    private static TextView btnColor;
    private static TextView btnInvert;
    private static TextView btnHud;
    private static TextView btnFont;
    private static TextView btnSaver;

    private static int lightLevel = 0;
    private static int lightMax = 24;
    private static boolean hasWarmth = false;
    private static int warmthLevel = 0;
    private static int warmthMax = 24;
    private static boolean wifiOn = false;
    private static boolean hasBt = false;
    private static boolean btOn = false;
    private static boolean invertOn = false;
    private static boolean hudOn = true;
    private static boolean isColorPanel = false;
    private static boolean colorOn = true;
    private static boolean aotRunning = false;
    private static int smoothMode = 2;
    private static int animMode = 0;
    private static String systemFont = "";
    private static String saverMode = "rotate";
    private static boolean saverTrans = true;
    private static String saverOne = "";
    private static String lastInfoText = "";
    private static long lastLightSendMs = 0L;
    private static long lastWarmthSendMs = 0L;

    private QuickPanelOverlay() {}

    static synchronized boolean isShowing() {
        return showing;
    }

    static synchronized void prewarm(Context ctx) {
        if (ctx == null || cachedCard != null) return;
        appCtx = ctx.getApplicationContext();
        try {
            ensureBuilt();
        } catch (Throwable ignored) {}
    }

    static synchronized boolean toggle(Context ctx) {
        if (showing) {
            dismiss();
            return true;
        }
        return show(ctx);
    }

    static synchronized void dismiss() {
        if (showing && cachedCard != null && wm != null) {
            try { wm.removeViewImmediate(cachedCard); } catch (Throwable ignored) {
                try { wm.removeView(cachedCard); } catch (Throwable ignored2) {}
            }
        }
        showing = false;
    }

    private static void ensureBuilt() {
        if (cachedCard != null) return;
        wm = (WindowManager) appCtx.getSystemService(Context.WINDOW_SERVICE);
        if (wm == null) return;

        LinearLayout card = new LinearLayout(appCtx) {
            @Override
            public boolean dispatchKeyEvent(KeyEvent event) {
                if (event.getKeyCode() == KeyEvent.KEYCODE_BACK && event.getAction() == KeyEvent.ACTION_UP) {
                    dismiss();
                    return true;
                }
                return super.dispatchKeyEvent(event);
            }

            @Override
            public boolean dispatchTouchEvent(MotionEvent event) {
                if (event != null) {
                    int act = event.getAction();
                    if (act == MotionEvent.ACTION_OUTSIDE) {
                        dismiss();
                        return true;
                    }
                    if (act == MotionEvent.ACTION_DOWN) {
                        float x = event.getX();
                        float y = event.getY();
                        if (x < 0 || x > getWidth() || y < 0 || y > getHeight()) {
                            dismiss();
                            return true;
                        }
                    }
                }
                return super.dispatchTouchEvent(event);
            }
        };
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.WHITE);
        cardBg.setStroke(FlatUi.dp(appCtx, 2), Color.BLACK);
        cardBg.setCornerRadius(0);
        card.setBackground(cardBg);
        int p = FlatUi.dp(appCtx, 14);
        card.setPadding(p, p, p, p);
        card.setClickable(true);
        card.setFocusableInTouchMode(true);

        txtInfo = new TextView(appCtx);
        txtInfo.setTextColor(Color.BLACK);
        txtInfo.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        txtInfo.setTypeface(Typeface.DEFAULT_BOLD);
        txtInfo.getPaint().setFakeBoldText(true);
        card.addView(txtInfo);

        // Row 0: Flat Backlight Progress Bar
        LinearLayout rLight = makeRow(10);
        rLight.setGravity(Gravity.CENTER_VERTICAL);
        TextView btnLightDn = FlatUi.makeBtn(appCtx, "－", false);
        btnLightDn.setPadding(FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8));
        btnLightDn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(Math.max(0, lightLevel - 2), true); }
        });
        rLight.addView(btnLightDn);

        lightBar = new FlatUi.FlatProgressBar(appCtx);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(0, FlatUi.dp(appCtx, 36), 1.0f);
        blp.leftMargin = FlatUi.dp(appCtx, 6);
        blp.rightMargin = FlatUi.dp(appCtx, 6);
        lightBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) setLight(lv, commit);
            }
        });
        rLight.addView(lightBar, blp);

        TextView btnLightUp = FlatUi.makeBtn(appCtx, "＋", false);
        btnLightUp.setPadding(FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8));
        btnLightUp.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(Math.min(lightMax, lightLevel + 2), true); }
        });
        rLight.addView(btnLightUp);

        btnLightToggle = FlatUi.makeBtn(appCtx, "关灯", false);
        btnLightToggle.setPadding(FlatUi.dp(appCtx, 10), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 10), FlatUi.dp(appCtx, 8));
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.leftMargin = FlatUi.dp(appCtx, 6);
        btnLightToggle.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(lightLevel > 0 ? 0 : lightMax / 2, true); }
        });
        rLight.addView(btnLightToggle, tlp);
        card.addView(rLight);

        // Row 0b: Auto-detected Flat Warmth Progress Bar (hidden on single-LED Kindles like KV/PW3)
        rowWarmth = makeRow(8);
        rowWarmth.setGravity(Gravity.CENTER_VERTICAL);
        TextView btnWarmDn = FlatUi.makeBtn(appCtx, "－", false);
        btnWarmDn.setPadding(FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8));
        btnWarmDn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setWarmth(Math.max(0, warmthLevel - 2), true); }
        });
        rowWarmth.addView(btnWarmDn);

        warmthBar = new FlatUi.FlatProgressBar(appCtx);
        warmthBar.setLabelPrefix("色温");
        LinearLayout.LayoutParams wblp = new LinearLayout.LayoutParams(0, FlatUi.dp(appCtx, 36), 1.0f);
        wblp.leftMargin = FlatUi.dp(appCtx, 6);
        wblp.rightMargin = FlatUi.dp(appCtx, 6);
        warmthBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) setWarmth(lv, commit);
            }
        });
        rowWarmth.addView(warmthBar, wblp);

        TextView btnWarmUp = FlatUi.makeBtn(appCtx, "＋", false);
        btnWarmUp.setPadding(FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 14), FlatUi.dp(appCtx, 8));
        btnWarmUp.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setWarmth(Math.min(warmthMax, warmthLevel + 2), true); }
        });
        rowWarmth.addView(btnWarmUp);

        btnWarmthToggle = FlatUi.makeBtn(appCtx, "关暖", false);
        btnWarmthToggle.setPadding(FlatUi.dp(appCtx, 10), FlatUi.dp(appCtx, 8), FlatUi.dp(appCtx, 10), FlatUi.dp(appCtx, 8));
        LinearLayout.LayoutParams wtlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        wtlp.leftMargin = FlatUi.dp(appCtx, 6);
        btnWarmthToggle.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setWarmth(warmthLevel > 0 ? 0 : warmthMax / 2, true); }
        });
        rowWarmth.addView(btnWarmthToggle, wtlp);
        rowWarmth.setVisibility(View.GONE);
        card.addView(rowWarmth);

        // Row 1: Display modes (+ Color/B&W power-saver toggle on Colorsoft)
        LinearLayout rMode = makeRow(10);
        TextView btnFull = FlatUi.makeBtn(appCtx, "清残影", false);
        FlatUi.attachPressInvert(appCtx, btnFull);
        btnFull.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dismiss(); KfbBridge.sendCmd("clear"); }
        });
        btnClear = FlatUi.makeBtn(appCtx, "清晰", false);
        btnClear.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setSmooth(2); }
        });
        btnFast = FlatUi.makeBtn(appCtx, "极速", false);
        btnFast.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setSmooth(1); }
        });
        btnColor = FlatUi.makeBtn(appCtx, "彩色", false);
        btnColor.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                colorOn = !colorOn;
                KfbBridge.sendCmd(colorOn ? "color 1" : "color 0");
                refreshUi();
            }
        });
        btnColor.setVisibility(View.GONE);
        btnInvert = FlatUi.makeBtn(appCtx, "反色", false);
        btnInvert.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                invertOn = !invertOn;
                KfbBridge.sendCmd("invert");
                refreshUi();
            }
        });
        btnHud = FlatUi.makeBtn(appCtx, "角标", false);
        btnHud.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hudOn = !hudOn;
                CornerHud.setEnabled(appCtx, hudOn);
                KfbBridge.applySetting("HUD_CORNER", hudOn ? "1" : "0");
                refreshUi();
            }
        });
        addEqual(rMode, btnFull, btnClear, btnFast, btnColor, btnInvert, btnHud);
        card.addView(rMode);

        // Row 2: Wi-Fi / BT / Font / Wallpaper / Uninstall
        LinearLayout rExtra = makeRow(10);
        btnWifi = FlatUi.makeBtn(appCtx, "Wi-Fi", false);
        btnWifi.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                wifiOn = !wifiOn;
                KfbBridge.sendCmd(wifiOn ? "wifi 1" : "wifi 0");
                refreshUi();
            }
        });
        btnBt = FlatUi.makeBtn(appCtx, "蓝牙", false);
        btnBt.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                btOn = !btOn;
                KfbBridge.sendCmd(btOn ? "bt 1" : "bt 0");
                refreshUi();
            }
        });
        btnBt.setVisibility(View.GONE);
        btnAnim = FlatUi.makeBtn(appCtx, "动画 关", false);
        btnAnim.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                animMode = (animMode > 0) ? 0 : 1;
                KfbBridge.applySetting("KFB_ANIM_MODE", String.valueOf(animMode));
                refreshUi();
            }
        });
        btnFont = FlatUi.makeBtn(appCtx, "字体", false);
        btnFont.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                FlatUi.showFontDialog(appCtx, systemFont, new Runnable() {
                    @Override public void run() {
                        mainHandler.postDelayed(new Runnable() {
                            @Override public void run() { if (showing) { loadState(); refreshUi(); } }
                        }, 300L);
                    }
                });
            }
        });
        btnSaver = FlatUi.makeBtn(appCtx, "壁纸", false);
        btnSaver.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                FlatUi.showWallpaperDialog(appCtx, saverMode, saverTrans, saverOne, new Runnable() {
                    @Override public void run() {
                        mainHandler.postDelayed(new Runnable() {
                            @Override public void run() { if (showing) { loadState(); refreshUi(); } }
                        }, 300L);
                    }
                });
            }
        });
        TextView btnUninst = FlatUi.makeBtn(appCtx, "卸载", false);
        FlatUi.attachPressInvert(appCtx, btnUninst);
        btnUninst.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { showUninstallDialog(); }
        });
        addEqual(rExtra, btnWifi, btnBt, btnAnim, btnFont, btnSaver, btnUninst);
        card.addView(rExtra);

        // Row 3: Home & Return to Kindle
        LinearLayout rSys = makeRow(12);
        TextView btnHome = FlatUi.makeBtn(appCtx, "回到桌面", false);
        FlatUi.attachPressInvert(appCtx, btnHome);
        btnHome.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                dismiss();
                Intent homeIntent = new Intent(appCtx, KioskActivity.class);
                homeIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_NO_ANIMATION);
                appCtx.startActivity(homeIntent);
            }
        });
        TextView btnKindle = FlatUi.makeBtn(appCtx, "返回 Kindle 书架", false);
        FlatUi.attachPressInvert(appCtx, btnKindle);
        btnKindle.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dismiss(); KfbBridge.sendCmd("exit"); }
        });
        addEqual(rSys, btnHome, btnKindle);
        card.addView(rSys);

        WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_SYSTEM_ALERT,
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
                PixelFormat.OPAQUE);
        lp.gravity = Gravity.TOP | Gravity.LEFT;
        lp.windowAnimations = 0;

        cachedCard = card;
        cachedLp = lp;
    }

    static synchronized boolean show(Context ctx) {
        if (ctx == null) return false;
        appCtx = ctx.getApplicationContext();
        try {
            ensureBuilt();
            if (cachedCard == null || wm == null) return false;
            loadState();
            refreshUi();
            if (!showing) {
                wm.addView(cachedCard, cachedLp);
                showing = true;
            }
            cachedCard.requestFocus();

            // Refresh live battery/mem asynchronously; only update header TextView if text actually changed
            KfbBridge.sendCmd("status");
            mainHandler.postDelayed(new Runnable() {
                @Override public void run() {
                    if (showing) {
                        updateHeaderOnly();
                    }
                }
            }, 300L);
            return true;
        } catch (Throwable ignored) {
            showing = false;
            return false;
        }
    }

    private static String formatInfoText(Map<String, String> st) {
        String bat = st.get("battery");
        String mem = st.get("memfree_mb");
        String disk = st.get("diskfree_mb");
        boolean aot = "1".equals(st.get("aot_running"));
        return "控制面板  ·  电量 " + (bat != null ? bat : "?") + "%  ·  内存 "
                + (mem != null ? mem : "?") + "MB  ·  空间 " + (disk != null ? disk : "?") + "MB"
                + (aot ? "  ·  加速中..." : "");
    }

    private static void updateHeaderOnly() {
        if (txtInfo == null || appCtx == null) return;
        Map<String, String> st = KfbBridge.readStatus(appCtx);
        String info = formatInfoText(st);
        if (!info.equals(lastInfoText)) {
            lastInfoText = info;
            txtInfo.setText(info);
        }
    }

    private static void loadState() {
        Map<String, String> set = KfbBridge.readSettings();
        Map<String, String> st = KfbBridge.readStatus(appCtx);
        systemFont = set.get("SYSTEM_FONT") != null ? set.get("SYSTEM_FONT").trim() : "";
        saverMode = set.get("SAVER_MODE") != null && !set.get("SAVER_MODE").trim().isEmpty()
                ? set.get("SAVER_MODE").trim() : "rotate";
        saverTrans = !"0".equals(set.get("KFB_SAVER_TRANS"));
        saverOne = set.get("SAVER_ONE") != null ? set.get("SAVER_ONE").trim() : "";
        invertOn = "1".equals(set.get("KFB_INVERT"));
        hudOn = !"0".equals(set.get("HUD_CORNER"));
        String model = st.get("model");
        isColorPanel = "cs".equals(model) || "ksc".equals(model);
        colorOn = !"0".equals(set.get("KFB_COLOR"));
        smoothMode = parseInt(set.get("KFB_SMOOTH"), 2);
        animMode = Math.max(0, Math.min(5, parseInt(set.get("KFB_ANIM_MODE"), 0)));
        lightMax = Math.max(1, parseInt(st.get("lightmax"), 24));
        lightLevel = Math.max(0, Math.min(lightMax, parseInt(st.get("light"), 0)));
        hasWarmth = "1".equals(st.get("haswarmth"));
        warmthMax = Math.max(1, parseInt(st.get("warmmax"), 24));
        warmthLevel = Math.max(0, Math.min(warmthMax, parseInt(st.get("warmth"), 0)));
        wifiOn = "1".equals(st.get("wifi"));
        hasBt = "1".equals(st.get("hasbt"));
        btOn = "1".equals(st.get("bt"));
        aotRunning = "1".equals(st.get("aot_running"));
        lastInfoText = formatInfoText(st);
        txtInfo.setText(lastInfoText);
    }

    private static void refreshUi() {
        lightBar.setMax(lightMax);
        lightBar.setLevel(lightLevel);
        btnLightToggle.setText(lightLevel > 0 ? "关灯" : "开灯");
        FlatUi.styleBtn(appCtx, btnLightToggle, lightLevel > 0);

        rowWarmth.setVisibility(hasWarmth ? View.VISIBLE : View.GONE);
        if (hasWarmth) {
            warmthBar.setMax(warmthMax);
            warmthBar.setLevel(warmthLevel);
            btnWarmthToggle.setText(warmthLevel > 0 ? "关暖" : "开暖");
            FlatUi.styleBtn(appCtx, btnWarmthToggle, warmthLevel > 0);
        }

        FlatUi.styleBtn(appCtx, btnClear, smoothMode == 2 || smoothMode == 3);
        FlatUi.styleBtn(appCtx, btnFast, smoothMode == 1 || smoothMode == 4);
        btnColor.setVisibility(isColorPanel ? View.VISIBLE : View.GONE);
        if (isColorPanel) {
            btnColor.setText(colorOn ? "彩色" : "黑白");
            FlatUi.styleBtn(appCtx, btnColor, colorOn);
        }
        FlatUi.styleBtn(appCtx, btnInvert, invertOn);
        btnHud.setText(hudOn ? "角标 开" : "角标 关");
        FlatUi.styleBtn(appCtx, btnHud, hudOn);
        btnWifi.setText(wifiOn ? "Wi-Fi 开" : "Wi-Fi 关");
        FlatUi.styleBtn(appCtx, btnWifi, wifiOn);
        btnBt.setVisibility(hasBt ? View.VISIBLE : View.GONE);
        if (hasBt) {
            btnBt.setText(btOn ? "蓝牙 开" : "蓝牙 关");
            FlatUi.styleBtn(appCtx, btnBt, btOn);
        }
        btnAnim.setText(animMode > 0 ? "动画 开" : "动画 关");
        FlatUi.styleBtn(appCtx, btnAnim, animMode > 0);
        btnFont.setText(systemFont.isEmpty() ? "字体:默认" : "字体:自定");
        FlatUi.styleBtn(appCtx, btnFont, !systemFont.isEmpty());
        if ("kindle".equals(saverMode)) btnSaver.setText("壁纸:原生");
        else if ("one".equals(saverMode)) btnSaver.setText("壁纸:单张");
        else btnSaver.setText("壁纸:轮换");
        FlatUi.styleBtn(appCtx, btnSaver, !"kindle".equals(saverMode));
    }

    private static void showUninstallDialog() {
        List<String> userApps = KfbBridge.getInstalledUserApps(appCtx);
        if (userApps == null || userApps.isEmpty()) return;
        final String[] pkgs = userApps.toArray(new String[userApps.size()]);
        final String[] labels = new String[pkgs.length];
        for (int i = 0; i < pkgs.length; i++) {
            labels[i] = KfbBridge.getAppLabel(appCtx, pkgs[i]) + " (" + pkgs[i] + ")";
        }
        FlatUi.showFlatListDialog(appCtx, "选择要卸载的应用", labels, -1, new FlatUi.OnItemPickListener() {
            @Override
            public void onPick(int which) {
                KfbBridge.sendCmd("uninstallapp " + pkgs[which]);
                dismiss();
            }
        });
    }

    private static void setSmooth(int m) {
        smoothMode = m;
        KfbBridge.applySetting("KFB_SMOOTH", String.valueOf(m));
        refreshUi();
    }

    private static void setLight(int lv, boolean commit) {
        lightLevel = Math.max(0, Math.min(lightMax, lv));
        lightBar.setLevel(lightLevel);
        btnLightToggle.setText(lightLevel > 0 ? "关灯" : "开灯");
        FlatUi.styleBtn(appCtx, btnLightToggle, lightLevel > 0);
        long now = System.currentTimeMillis();
        if (commit || now - lastLightSendMs >= 120L) {
            lastLightSendMs = now;
            KfbBridge.sendCmd("light " + lightLevel);
        }
    }

    private static void setWarmth(int lv, boolean commit) {
        warmthLevel = Math.max(0, Math.min(warmthMax, lv));
        warmthBar.setLevel(warmthLevel);
        btnWarmthToggle.setText(warmthLevel > 0 ? "关暖" : "开暖");
        FlatUi.styleBtn(appCtx, btnWarmthToggle, warmthLevel > 0);
        long now = System.currentTimeMillis();
        if (commit || now - lastWarmthSendMs >= 120L) {
            lastWarmthSendMs = now;
            KfbBridge.sendCmd("warmth " + warmthLevel);
        }
    }

    private static LinearLayout makeRow(int topMarginDp) {
        LinearLayout row = new LinearLayout(appCtx);
        row.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.topMargin = FlatUi.dp(appCtx, topMarginDp);
        row.setLayoutParams(lp);
        return row;
    }

    private static void addEqual(LinearLayout row, TextView... views) {
        for (int i = 0; i < views.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
            if (i > 0) lp.leftMargin = FlatUi.dp(appCtx, 6);
            row.addView(views[i], lp);
        }
    }

    private static int parseInt(String s, int def) {
        if (s == null) return def;
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }
}
