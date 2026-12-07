package com.veradroid.mini;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * 100% Flat Monochrome E-Ink Top Control Panel.
 * Features: custom razor-flat backlight progress bar (zero 3D SeekBar), Home / App switcher,
 * Refresh modes, Wi-Fi, Global Font picker, Wallpaper rotation mode, APK install/uninstall, Return to Kindle.
 */
public class MiniPanelActivity extends Activity {
    private int lightLevel = 0;
    private int lightMax = 24;
    private int smoothMode = 2;
    private boolean wifiOn = false;
    private boolean hasBt = false;
    private boolean btOn = false;
    private boolean invertOn = false;
    private boolean hudOn = true;
    private boolean aotDone = false;
    private boolean aotRunning = false;
    private String systemFont = "";
    private String saverMode = "rotate";
    private boolean saverTrans = true;
    private String saverOne = "";
    private List<String> userApps;
    private long lastLightSendMs = 0L;

    private TextView txtInfo;
    private FlatUi.FlatProgressBar lightBar;
    private TextView btnLightToggle;
    private TextView btnWifi;
    private TextView btnBt;
    private TextView btnClear;
    private TextView btnFast;
    private TextView btnInvert;
    private TextView btnHud;
    private TextView btnFont;
    private TextView btnSaver;
    private TextView btnOpt;
    private LinearLayout appRow;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        overridePendingTransition(0, 0);
        Window w = getWindow();
        if (w != null) {
            w.setBackgroundDrawableResource(android.R.color.transparent);
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT);
        }

        FrameLayout backdrop = new FrameLayout(this);
        backdrop.setBackgroundColor(Color.TRANSPARENT);
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) { closePanel(); }
        });

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.WHITE);
        cardBg.setStroke(FlatUi.dp(this, 2), Color.BLACK);
        cardBg.setCornerRadius(0);
        card.setBackground(cardBg);
        int p = FlatUi.dp(this, 14);
        card.setPadding(p, p, p, p);
        card.setClickable(true);

        // Header status
        txtInfo = new TextView(this);
        txtInfo.setTextColor(Color.BLACK);
        txtInfo.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        txtInfo.setTypeface(Typeface.DEFAULT_BOLD);
        card.addView(txtInfo);

        // Row 0: Pure Flat E-Ink Backlight Progress Bar (NO 3D SeekBar!)
        LinearLayout rLight = makeRow(10);
        rLight.setGravity(Gravity.CENTER_VERTICAL);
        TextView btnLightDn = FlatUi.makeBtn(this, "－", false);
        btnLightDn.setPadding(FlatUi.dp(this, 14), FlatUi.dp(this, 8), FlatUi.dp(this, 14), FlatUi.dp(this, 8));
        btnLightDn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(Math.max(0, lightLevel - 2), true); }
        });
        rLight.addView(btnLightDn);

        lightBar = new FlatUi.FlatProgressBar(this);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                0, FlatUi.dp(this, 36), 1.0f);
        blp.leftMargin = FlatUi.dp(this, 6);
        blp.rightMargin = FlatUi.dp(this, 6);
        lightBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) setLight(lv, commit);
            }
        });
        rLight.addView(lightBar, blp);

        TextView btnLightUp = FlatUi.makeBtn(this, "＋", false);
        btnLightUp.setPadding(FlatUi.dp(this, 14), FlatUi.dp(this, 8), FlatUi.dp(this, 14), FlatUi.dp(this, 8));
        btnLightUp.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(Math.min(lightMax, lightLevel + 2), true); }
        });
        rLight.addView(btnLightUp);

        btnLightToggle = FlatUi.makeBtn(this, "关灯", false);
        btnLightToggle.setPadding(FlatUi.dp(this, 10), FlatUi.dp(this, 8), FlatUi.dp(this, 10), FlatUi.dp(this, 8));
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.leftMargin = FlatUi.dp(this, 6);
        btnLightToggle.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setLight(lightLevel > 0 ? 0 : lightMax / 2, true); }
        });
        rLight.addView(btnLightToggle, tlp);
        card.addView(rLight);

        // Row 1: Home + Quick App Switcher
        appRow = makeRow(10);
        card.addView(appRow);

        // Row 2: Refresh & Smooth mode
        LinearLayout rMode = makeRow(10);
        TextView btnFull = FlatUi.makeBtn(this, "清残影", false);
        FlatUi.attachPressInvert(this, btnFull);
        btnFull.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { KfbBridge.sendCmd("clear"); closePanel(); }
        });
        btnClear = FlatUi.makeBtn(this, "清晰", false);
        btnClear.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setSmooth(2); }
        });
        btnFast = FlatUi.makeBtn(this, "极速", false);
        btnFast.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { setSmooth(1); }
        });
        btnInvert = FlatUi.makeBtn(this, "反色", false);
        btnInvert.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                invertOn = !invertOn;
                KfbBridge.sendCmd("invert");
                refreshUi();
            }
        });
        btnHud = FlatUi.makeBtn(this, "角标", false);
        btnHud.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hudOn = !hudOn;
                CornerHud.setEnabled(MiniPanelActivity.this, hudOn);
                KfbBridge.applySetting("HUD_CORNER", hudOn ? "1" : "0");
                refreshUi();
            }
        });
        addEqual(rMode, btnFull, btnClear, btnFast, btnInvert, btnHud);
        card.addView(rMode);

        // Row 3: Wi-Fi / (auto-detected BT) / Font / Wallpaper / AOT / Uninstall
        LinearLayout rExtra = makeRow(10);
        btnWifi = FlatUi.makeBtn(this, "Wi-Fi", false);
        btnWifi.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                wifiOn = !wifiOn;
                KfbBridge.sendCmd(wifiOn ? "wifi 1" : "wifi 0");
                refreshUi();
            }
        });
        btnBt = FlatUi.makeBtn(this, "蓝牙", false);
        btnBt.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                btOn = !btOn;
                KfbBridge.sendCmd(btOn ? "bt 1" : "bt 0");
                refreshUi();
            }
        });
        btnBt.setVisibility(View.GONE);
        final Handler h = new Handler(Looper.getMainLooper());
        btnFont = FlatUi.makeBtn(this, "字体", false);
        btnFont.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                FlatUi.showFontDialog(MiniPanelActivity.this, systemFont, new Runnable() {
                    @Override public void run() {
                        h.postDelayed(new Runnable() {
                            @Override public void run() { if (!isFinishing()) { loadState(); refreshUi(); } }
                        }, 300L);
                    }
                });
            }
        });
        btnSaver = FlatUi.makeBtn(this, "壁纸", false);
        btnSaver.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                FlatUi.showWallpaperDialog(MiniPanelActivity.this, saverMode, saverTrans, saverOne, new Runnable() {
                    @Override public void run() {
                        h.postDelayed(new Runnable() {
                            @Override public void run() { if (!isFinishing()) { loadState(); refreshUi(); } }
                        }, 300L);
                    }
                });
            }
        });
        btnOpt = FlatUi.makeBtn(this, "加速软件", false);
        btnOpt.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (aotRunning) {
                    FlatUi.showFlatConfirmDialog(MiniPanelActivity.this,
                            "正在加速编译中",
                            "后台正在将软件编译为本地机器码，请保持屏幕开启稍等 1–2 分钟，完成后此按钮会自动变为「已加速」。",
                            "知道了", null, null);
                } else if (aotDone) {
                    FlatUi.showFlatConfirmDialog(MiniPanelActivity.this,
                            "全部软件已完成加速",
                            "当前已安装的所有软件都已编译为本地 ARM 机器码，无需重复点击。\n\n仅在以后新安装或升级软件 APK 后，才需要再次运行。",
                            "知道了", null, null);
                } else {
                    FlatUi.showFlatConfirmDialog(MiniPanelActivity.this,
                            "一次性预编译加速软件",
                            "将已安装的全部软件（微信读书、EinkBro 等）一次性预编译为本地 ARM 机器码（约需 1–3 分钟，建议插电或高电量执行）。完成后按钮会变为「已加速」，无需重复点击。",
                            "立即加速",
                            new Runnable() {
                                @Override public void run() {
                                    KfbBridge.sendCmd("aotall");
                                    closePanel();
                                }
                            },
                            "取消");
                }
            }
        });
        TextView btnUninst = FlatUi.makeBtn(this, "卸载", false);
        FlatUi.attachPressInvert(this, btnUninst);
        btnUninst.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { showUninstallDialog(); }
        });
        addEqual(rExtra, btnWifi, btnBt, btnFont, btnSaver, btnOpt, btnUninst);
        card.addView(rExtra);

        // Row 4: Return to Kindle (rests white, flashes black only while pressed)
        LinearLayout rSys = makeRow(12);
        TextView btnKindle = FlatUi.makeBtn(this, "返回 Kindle 书架", false);
        FlatUi.attachPressInvert(this, btnKindle);
        btnKindle.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { KfbBridge.sendCmd("exit"); closePanel(); }
        });
        addEqual(rSys, btnKindle);
        card.addView(rSys);

        FrameLayout.LayoutParams cp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP);
        backdrop.addView(card, cp);
        setContentView(backdrop);

        KfbBridge.sendCmd("status");
        loadState();
        refreshUi();
    }

    private void loadState() {
        Map<String, String> set = KfbBridge.readSettings();
        Map<String, String> st = KfbBridge.readStatus(this);
        systemFont = set.get("SYSTEM_FONT") != null ? set.get("SYSTEM_FONT").trim() : "";
        saverMode = set.get("SAVER_MODE") != null && !set.get("SAVER_MODE").trim().isEmpty()
                ? set.get("SAVER_MODE").trim() : "rotate";
        saverTrans = !"0".equals(set.get("KFB_SAVER_TRANS"));
        saverOne = set.get("SAVER_ONE") != null ? set.get("SAVER_ONE").trim() : "";
        invertOn = "1".equals(set.get("KFB_INVERT"));
        hudOn = !"0".equals(set.get("HUD_CORNER"));
        userApps = KfbBridge.getInstalledUserApps(this);
        smoothMode = parseInt(set.get("KFB_SMOOTH"), 2);
        lightMax = Math.max(1, parseInt(st.get("lightmax"), 24));
        lightLevel = Math.max(0, Math.min(lightMax, parseInt(st.get("light"), 0)));
        wifiOn = "1".equals(st.get("wifi"));
        hasBt = "1".equals(st.get("hasbt"));
        btOn = "1".equals(st.get("bt"));
        aotDone = "1".equals(st.get("aot_done"));
        aotRunning = "1".equals(st.get("aot_running"));
        String bat = st.get("battery");
        String mem = st.get("memfree_mb");
        String disk = st.get("diskfree_mb");
        txtInfo.setText("控制面板  ·  电量 " + (bat != null ? bat : "?") + "%  ·  内存 "
                + (mem != null ? mem : "?") + "MB  ·  空间 " + (disk != null ? disk : "?") + "MB");
    }

    private void refreshUi() {
        lightBar.setMax(lightMax);
        lightBar.setLevel(lightLevel);
        btnLightToggle.setText(lightLevel > 0 ? "关灯" : "开灯");
        FlatUi.styleBtn(this, btnLightToggle, lightLevel > 0);

        appRow.removeAllViews();
        List<TextView> btns = new ArrayList<TextView>();
        TextView btnHome = FlatUi.makeBtn(this, "回到桌面", false);
        FlatUi.attachPressInvert(this, btnHome);
        btnHome.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                Intent h = new Intent(MiniPanelActivity.this, KioskActivity.class);
                h.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_NO_ANIMATION);
                startActivity(h);
                closePanel();
            }
        });
        btns.add(btnHome);
        if (userApps != null) {
            for (int i = 0; i < userApps.size() && btns.size() < 4; i++) {
                final String pkg = userApps.get(i);
                if (KfbBridge.PKG_VERAIME.equals(pkg)) continue;
                TextView b = FlatUi.makeBtn(this, KfbBridge.getAppLabel(this, pkg), false);
                FlatUi.attachPressInvert(this, b);
                b.setOnClickListener(new View.OnClickListener() {
                    @Override public void onClick(View v) {
                        KfbBridge.sendCmd("launch " + pkg);
                        closePanel();
                    }
                });
                btns.add(b);
            }
        }
        addEqual(appRow, btns.toArray(new TextView[btns.size()]));

        FlatUi.styleBtn(this, btnClear, smoothMode == 2 || smoothMode == 3);
        FlatUi.styleBtn(this, btnFast, smoothMode == 1 || smoothMode == 4);
        FlatUi.styleBtn(this, btnInvert, invertOn);
        btnHud.setText(hudOn ? "角标 开" : "角标 关");
        FlatUi.styleBtn(this, btnHud, hudOn);
        btnWifi.setText(wifiOn ? "Wi-Fi 开" : "Wi-Fi 关");
        FlatUi.styleBtn(this, btnWifi, wifiOn);
        btnBt.setVisibility(hasBt ? View.VISIBLE : View.GONE);
        if (hasBt) {
            btnBt.setText(btOn ? "蓝牙 开" : "蓝牙 关");
            FlatUi.styleBtn(this, btnBt, btOn);
        }
        btnFont.setText(systemFont.isEmpty() ? "字体:默认" : "字体:自定");
        FlatUi.styleBtn(this, btnFont, !systemFont.isEmpty());
        if ("kindle".equals(saverMode)) btnSaver.setText("壁纸:原生");
        else if ("one".equals(saverMode)) btnSaver.setText("壁纸:单张");
        else btnSaver.setText("壁纸:轮换");
        FlatUi.styleBtn(this, btnSaver, !"kindle".equals(saverMode));
        btnOpt.setText(aotRunning ? "加速中..." : (aotDone ? "已加速" : "加速软件"));
        FlatUi.styleBtn(this, btnOpt, aotDone || aotRunning);
    }

    private void showUninstallDialog() {
        if (userApps == null || userApps.isEmpty()) return;
        final String[] pkgs = userApps.toArray(new String[userApps.size()]);
        final String[] labels = new String[pkgs.length];
        for (int i = 0; i < pkgs.length; i++) {
            labels[i] = KfbBridge.getAppLabel(this, pkgs[i]) + " (" + pkgs[i] + ")";
        }
        FlatUi.showFlatListDialog(this, "选择要卸载的应用", labels, -1, new FlatUi.OnItemPickListener() {
            @Override
            public void onPick(int which) {
                KfbBridge.sendCmd("uninstallapp " + pkgs[which]);
                closePanel();
            }
        });
    }

    private void setSmooth(int m) {
        smoothMode = m;
        KfbBridge.applySetting("KFB_SMOOTH", String.valueOf(m));
        refreshUi();
    }

    private void setLight(int lv, boolean commit) {
        lightLevel = Math.max(0, Math.min(lightMax, lv));
        lightBar.setLevel(lightLevel);
        btnLightToggle.setText(lightLevel > 0 ? "关灯" : "开灯");
        FlatUi.styleBtn(this, btnLightToggle, lightLevel > 0);
        long now = System.currentTimeMillis();
        if (commit || now - lastLightSendMs >= 120L) {
            lastLightSendMs = now;
            KfbBridge.sendCmd("light " + lightLevel);
        }
    }

    private void closePanel() {
        try {
            if (isTaskRoot()) {
                finishAndRemoveTask();
            } else {
                finish();
            }
        } catch (Throwable ignored) {
            finish();
        }
        overridePendingTransition(0, 0);
    }

    private LinearLayout makeRow(int topMarginDp) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.topMargin = FlatUi.dp(this, topMarginDp);
        row.setLayoutParams(lp);
        return row;
    }

    private void addEqual(LinearLayout row, TextView... views) {
        for (int i = 0; i < views.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
            if (i > 0) lp.leftMargin = FlatUi.dp(this, 6);
            row.addView(views[i], lp);
        }
    }

    private int parseInt(String s, int def) {
        if (s == null) return def;
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }
}
