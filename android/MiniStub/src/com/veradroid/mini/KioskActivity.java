package com.veradroid.mini;

import android.app.Activity;
import android.app.Dialog;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.UserManager;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Ultra-Light Flat Minimalist E-Ink Desktop (HOME Launcher).
 * Displays installed APKs (WeRead, EinkBro, VeraIME, etc.) as razor-flat monochrome tiles,
 * plus a pure flat backlight progress bar and quick utility bar. Zero 3D/shadow/gradient bloat.
 */
public class KioskActivity extends Activity {
    private static final File INSTALLING_FLAG = new File("/dev/kfb/ctl/installing.apk");
    private static final File STAGING_APK = new File("/data/local/tmp/vdinst.apk");
    private static final File AOT_BUSY_FILE = new File("/dev/kfb/ctl/aot.busy");

    private static WeakReference<KioskActivity> activeRef;

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private BroadcastReceiver mUnlockReceiver;

    private TextView txtClock;
    private TextView txtMeta;
    private LinearLayout appGrid;
    private FlatUi.FlatProgressBar lightBar;
    private TextView btnWifi;
    private TextView btnFont;
    private TextView btnSaver;

    private String homeTitle = "kinadriod";

    private int lightLevel = 0;
    private int lightMax = 24;
    private boolean wifiOn = false;
    private String systemFont = "";
    private String saverMode = "rotate";
    private boolean saverTrans = true;
    private String saverOne = "";
    private long lastLightSendMs = 0L;

    private boolean lastBusyState = false;

    private final Runnable mRefreshTask = new Runnable() {
        @Override
        public void run() {
            if (!isFinishing()) {
                refreshAll();
                mHandler.postDelayed(this, lastBusyState ? 3000L : 15000L);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        overridePendingTransition(0, 0);
        buildUi();
        CornerHud.init(this);
        if (!isUserUnlockedSafe()) {
            registerUnlock();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        activeRef = new WeakReference<KioskActivity>(this);
        CornerHud.setOnDesktop(this, true);
        KfbBridge.writeFg("com.veradroid.mini");
        KfbBridge.sendCmd("status");
        refreshAll();
        mHandler.removeCallbacks(mRefreshTask);
        mHandler.postDelayed(mRefreshTask, lastBusyState ? 3000L : 15000L);
    }

    @Override
    protected void onPause() {
        mHandler.removeCallbacks(mRefreshTask);
        super.onPause();
    }

    @Override
    protected void onStop() {
        super.onStop();
        CornerHud.setOnDesktop(this, false);
    }

    @Override
    protected void onDestroy() {
        mHandler.removeCallbacks(mRefreshTask);
        unregisterUnlock();
        super.onDestroy();
    }

    @Override
    public void onBackPressed() {
        // Stay on desktop; user can tap "返回 Kindle" or hold bottom-left corner
    }

    private void buildUi() {
        int pad = FlatUi.dp(this, 18);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.WHITE);
        root.setPadding(pad, FlatUi.dp(this, 14), pad, FlatUi.dp(this, 16));

        // --- 1. Top Minimalist Header Bar ---
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        LinearLayout leftBox = new LinearLayout(this);
        leftBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);

        txtClock = new TextView(this);
        txtClock.setTextColor(Color.BLACK);
        txtClock.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
        txtClock.setTypeface(Typeface.DEFAULT_BOLD);
        leftBox.addView(txtClock);

        txtMeta = new TextView(this);
        txtMeta.setTextColor(Color.BLACK);
        txtMeta.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        leftBox.addView(txtMeta);
        header.addView(leftBox, leftLp);

        TextView btnUpdate = FlatUi.makeBtn(this, "更新", false);
        FlatUi.attachPressInvert(this, btnUpdate);
        btnUpdate.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 8), FlatUi.dp(this, 12), FlatUi.dp(this, 8));
        btnUpdate.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startOnlineUpdateFlow();
            }
        });
        header.addView(btnUpdate);

        TextView btnPanel = FlatUi.makeBtn(this, "控制面板", false);
        FlatUi.attachPressInvert(this, btnPanel);
        btnPanel.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 8), FlatUi.dp(this, 12), FlatUi.dp(this, 8));
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        plp.leftMargin = FlatUi.dp(this, 8);
        btnPanel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (QuickPanelOverlay.show(KioskActivity.this)) return;
                Intent i = new Intent(KioskActivity.this, MiniPanelActivity.class);
                i.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
                startActivity(i);
                overridePendingTransition(0, 0);
            }
        });
        header.addView(btnPanel, plp);

        TextView btnKindle = FlatUi.makeBtn(this, "返回 Kindle", false);
        FlatUi.attachPressInvert(this, btnKindle);
        btnKindle.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 8), FlatUi.dp(this, 12), FlatUi.dp(this, 8));
        LinearLayout.LayoutParams klp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        klp.leftMargin = FlatUi.dp(this, 8);
        btnKindle.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                KfbBridge.sendCmd("exit");
            }
        });
        header.addView(btnKindle, klp);

        root.addView(header);
        root.addView(FlatUi.makeDivider(this, 12));

        // --- 2. Main Top-Left Compact Flat App Grid (no outer box) ---
        LinearLayout centerWrap = new LinearLayout(this);
        centerWrap.setOrientation(LinearLayout.VERTICAL);
        centerWrap.setGravity(Gravity.TOP | Gravity.LEFT);
        centerWrap.setPadding(0, FlatUi.dp(this, 18), 0, 0);
        LinearLayout.LayoutParams cwLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1.0f);

        appGrid = new LinearLayout(this);
        appGrid.setOrientation(LinearLayout.VERTICAL);
        appGrid.setGravity(Gravity.TOP | Gravity.LEFT);
        centerWrap.addView(appGrid, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
        root.addView(centerWrap, cwLp);

        // --- 3. Bottom Flat Backlight & Quick Utility Bar ---
        root.addView(FlatUi.makeDivider(this, 0));

        LinearLayout lightRow = new LinearLayout(this);
        lightRow.setOrientation(LinearLayout.HORIZONTAL);
        lightRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams lrLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lrLp.topMargin = FlatUi.dp(this, 12);

        TextView btnMinus = FlatUi.makeBtn(this, "－", false);
        btnMinus.setPadding(FlatUi.dp(this, 16), FlatUi.dp(this, 8), FlatUi.dp(this, 16), FlatUi.dp(this, 8));
        btnMinus.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setLight(Math.max(0, lightLevel - 2), true);
            }
        });
        lightRow.addView(btnMinus);

        lightBar = new FlatUi.FlatProgressBar(this);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(
                0, FlatUi.dp(this, 38), 1.0f);
        barLp.leftMargin = FlatUi.dp(this, 8);
        barLp.rightMargin = FlatUi.dp(this, 8);
        lightBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override
            public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) setLight(lv, commit);
            }
        });
        lightRow.addView(lightBar, barLp);

        TextView btnPlus = FlatUi.makeBtn(this, "＋", false);
        btnPlus.setPadding(FlatUi.dp(this, 16), FlatUi.dp(this, 8), FlatUi.dp(this, 16), FlatUi.dp(this, 8));
        btnPlus.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setLight(Math.min(lightMax, lightLevel + 2), true);
            }
        });
        lightRow.addView(btnPlus);
        root.addView(lightRow, lrLp);

        // Quick flat action buttons row
        LinearLayout utilRow = new LinearLayout(this);
        utilRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams urLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        urLp.topMargin = FlatUi.dp(this, 10);

        btnWifi = FlatUi.makeBtn(this, "Wi-Fi", false);
        btnWifi.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                wifiOn = !wifiOn;
                KfbBridge.sendCmd(wifiOn ? "wifi 1" : "wifi 0");
                updateBottomButtons();
            }
        });

        TextView btnClear = FlatUi.makeBtn(this, "清残影", false);
        FlatUi.attachPressInvert(this, btnClear);
        btnClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                KfbBridge.sendCmd("clear");
            }
        });

        btnFont = FlatUi.makeBtn(this, "字体", false);
        btnFont.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                FlatUi.showFontDialog(KioskActivity.this, systemFont, new Runnable() {
                    @Override public void run() {
                        mHandler.postDelayed(new Runnable() {
                            @Override public void run() { refreshAll(); }
                        }, 300L);
                    }
                });
            }
        });

        btnSaver = FlatUi.makeBtn(this, "壁纸:轮换", false);
        btnSaver.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                FlatUi.showWallpaperDialog(KioskActivity.this, saverMode, saverTrans, saverOne, new Runnable() {
                    @Override public void run() {
                        mHandler.postDelayed(new Runnable() {
                            @Override public void run() { refreshAll(); }
                        }, 300L);
                    }
                });
            }
        });

        addEqual(utilRow, btnWifi, btnClear, btnFont, btnSaver);
        root.addView(utilRow, urLp);

        setContentView(root);
    }

    static void notifyTitleChanged(final String newTitle) {
        final WeakReference<KioskActivity> ref = activeRef;
        final KioskActivity act = ref != null ? ref.get() : null;
        if (act == null || act.isFinishing()) return;
        act.mHandler.post(new Runnable() {
            @Override
            public void run() {
                if (act.isFinishing() || act.txtClock == null) return;
                act.homeTitle = (newTitle != null && !newTitle.trim().isEmpty()) ? newTitle.trim() : "kinadriod";
                String timeStr = new SimpleDateFormat("HH:mm", Locale.US).format(new Date());
                act.txtClock.setText(act.homeTitle + "  " + timeStr);
            }
        });
    }

    private void refreshAll() {
        String timeStr = new SimpleDateFormat("HH:mm", Locale.US).format(new Date());
        Map<String, String> st = KfbBridge.readStatus(this);
        Map<String, String> set = KfbBridge.readSettings();

        String bat = st.get("battery");
        String mem = st.get("memfree_mb");
        String disk = st.get("diskfree_mb");
        homeTitle = KfbBridge.getHomeTitle(set);
        txtClock.setText(homeTitle + "  " + timeStr);
        txtMeta.setText("电量 " + (bat != null ? bat : "?") + "%  ·  空余内存 "
                + (mem != null ? mem : "?") + "MB  ·  剩余空间 " + (disk != null ? disk : "?") + "MB");

        lightMax = Math.max(1, parseInt(st.get("lightmax"), 24));
        lightLevel = Math.max(0, Math.min(lightMax, parseInt(st.get("light"), lightLevel)));
        lightBar.setMax(lightMax);
        lightBar.setLevel(lightLevel);

        wifiOn = "1".equals(st.get("wifi"));
        String sf = set.get("SYSTEM_FONT");
        systemFont = sf != null ? sf.trim() : "";
        String sm = set.get("SAVER_MODE");
        saverMode = (sm != null && !sm.trim().isEmpty()) ? sm.trim() : "rotate";
        saverTrans = !"0".equals(set.get("KFB_SAVER_TRANS"));
        String so = set.get("SAVER_ONE");
        saverOne = so != null ? so.trim() : "";
        updateBottomButtons();

        rebuildAppGrid();
    }

    private void updateBottomButtons() {
        btnWifi.setText(wifiOn ? "Wi-Fi 开" : "Wi-Fi 关");
        FlatUi.styleBtn(this, btnWifi, wifiOn);
        btnFont.setText(systemFont.isEmpty() ? "字体:默认" : "字体:自定");
        FlatUi.styleBtn(this, btnFont, !systemFont.isEmpty());
        if ("kindle".equals(saverMode)) btnSaver.setText("壁纸:原生");
        else if ("one".equals(saverMode)) btnSaver.setText("壁纸:单张");
        else btnSaver.setText("壁纸:轮换");
        FlatUi.styleBtn(this, btnSaver, !"kindle".equals(saverMode));
    }

    private Set<String> readAotBusyPkgs() {
        Set<String> set = new HashSet<String>();
        if (!AOT_BUSY_FILE.isFile() || !AOT_BUSY_FILE.canRead()) return set;
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(AOT_BUSY_FILE), StandardCharsets.UTF_8));
            String line;
            while ((line = br.readLine()) != null) {
                String p = line.trim();
                if (!p.isEmpty()) set.add(p);
            }
        } catch (Throwable ignored) {
        } finally {
            if (br != null) { try { br.close(); } catch (Throwable ignored) {} }
        }
        return set;
    }

    private boolean isInstallingNow() {
        return INSTALLING_FLAG.exists() || STAGING_APK.exists();
    }

    private boolean isPkgBlocked(String pkg, boolean installing, Set<String> busyPkgs) {
        if (installing) return true;
        if (busyPkgs == null || busyPkgs.isEmpty()) return false;
        return busyPkgs.contains("*") || busyPkgs.contains(pkg);
    }

    private void rebuildAppGrid() {
        appGrid.removeAllViews();
        boolean installing = isInstallingNow();
        Set<String> busyPkgs = readAotBusyPkgs();
        lastBusyState = installing || !busyPkgs.isEmpty();

        List<String> apps = KfbBridge.getInstalledUserApps(this);
        if (apps.isEmpty()) {
            TextView empty = new TextView(this);
            empty.setText(lastBusyState
                    ? "正在安装并加速 APK，完成后即可打开，请稍候..."
                    : "尚未检测到应用，请将 .apk 放入 kinadriod/apks/ 后重启");
            empty.setTextColor(Color.BLACK);
            empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
            empty.setTypeface(Typeface.DEFAULT_BOLD);
            empty.getPaint().setFakeBoldText(true);
            empty.setGravity(Gravity.LEFT);
            empty.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 12), FlatUi.dp(this, 4), FlatUi.dp(this, 12));
            appGrid.addView(empty);
            return;
        }

        if (lastBusyState) {
            TextView banner = new TextView(this);
            banner.setText(installing
                    ? "正在安装新应用，完成后将自动加速优化，请稍候..."
                    : "正在为新应用进行原生加速优化（完成后自动解锁），请稍候...");
            banner.setTextColor(Color.BLACK);
            banner.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
            banner.setTypeface(Typeface.DEFAULT_BOLD);
            banner.getPaint().setFakeBoldText(true);
            banner.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 8), FlatUi.dp(this, 12), FlatUi.dp(this, 8));
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(Color.WHITE);
            bg.setStroke(FlatUi.dp(this, 1), Color.BLACK);
            banner.setBackground(bg);
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            blp.bottomMargin = FlatUi.dp(this, 14);
            appGrid.addView(banner, blp);
        }

        int cols = 4;
        int itemW = FlatUi.dp(this, 78);
        int gapX = FlatUi.dp(this, 14);
        int idx = 0;
        while (idx < apps.size()) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.LEFT | Gravity.TOP);
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            if (idx > 0) rlp.topMargin = FlatUi.dp(this, 16);

            for (int c = 0; c < cols && idx < apps.size(); c++) {
                String pkg = apps.get(idx);
                LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                        itemW, LinearLayout.LayoutParams.WRAP_CONTENT);
                if (c > 0) clp.leftMargin = gapX;
                row.addView(makeAppCard(pkg, isPkgBlocked(pkg, installing, busyPkgs)), clp);
                idx++;
            }
            appGrid.addView(row, rlp);
        }
    }

    private View makeAppCard(final String pkg, final boolean blocked) {
        final LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER_HORIZONTAL);
        item.setBackgroundColor(Color.TRANSPARENT);
        item.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 4), FlatUi.dp(this, 4), FlatUi.dp(this, 4));

        final FlatUi.FlatIconView icon = new FlatUi.FlatIconView(this, KfbBridge.iconKindFor(pkg));
        int iconSz = FlatUi.dp(this, 48);
        item.addView(icon, new LinearLayout.LayoutParams(iconSz, iconSz));

        TextView title = new TextView(this);
        title.setText(KfbBridge.getAppLabel(this, pkg));
        title.setTextColor(Color.BLACK);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.getPaint().setFakeBoldText(true);
        title.setGravity(Gravity.CENTER);
        title.setSingleLine(true);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.topMargin = FlatUi.dp(this, 6);
        item.addView(title, tlp);

        if (blocked) {
            TextView tag = new TextView(this);
            tag.setText(isInstallingNow() ? "安装中..." : "加速中...");
            tag.setTextColor(Color.WHITE);
            tag.setBackgroundColor(Color.BLACK);
            tag.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
            tag.setTypeface(Typeface.DEFAULT_BOLD);
            tag.setGravity(Gravity.CENTER);
            tag.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 1), FlatUi.dp(this, 4), FlatUi.dp(this, 1));
            LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            glp.topMargin = FlatUi.dp(this, 3);
            item.addView(tag, glp);
        }

        item.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openApp(pkg);
            }
        });
        return item;
    }

    private void openApp(String pkg) {
        boolean installing = isInstallingNow();
        Set<String> busyPkgs = readAotBusyPkgs();
        if (isPkgBlocked(pkg, installing, busyPkgs)) {
            String label = KfbBridge.getAppLabel(this, pkg);
            String msg = installing
                    ? "正在安装新应用，完成后将自动进行原生加速，请稍候片刻再打开。"
                    : "「" + label + "」正在进行原生加速优化，完成后会自动解锁，请稍候片刻再打开。";
            FlatUi.showFlatConfirmDialog(this, "请稍候", msg, "知道了", null, null);
            refreshAll();
            return;
        }
        KfbBridge.writeFg(pkg);
        CornerHud.setOnDesktop(this, false);
        // For reading/browser apps, ask host to clean inactive heavy app for maximum RAM
        if (!KfbBridge.PKG_VERAIME.equals(pkg)) {
            KfbBridge.sendCmd("prep " + pkg);
        }
        try {
            Intent launch = getPackageManager().getLaunchIntentForPackage(pkg);
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION);
                startActivity(launch);
                overridePendingTransition(0, 0);
                return;
            }
        } catch (Throwable ignored) {}

        // Fallback for VeraIME (.TestActivity or system IME info)
        if (KfbBridge.PKG_VERAIME.equals(pkg)) {
            try {
                Intent i = new Intent();
                i.setComponent(new ComponentName(pkg, pkg + ".TestActivity"));
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION);
                startActivity(i);
                overridePendingTransition(0, 0);
                return;
            } catch (Throwable ignored) {}
            FlatUi.showFlatConfirmDialog(this, "VeraIME 轻量输入法",
                    "VeraIME 已启用并设为默认输入法，在微信读书或 EinkBro 点击任意输入框即可自动弹出。",
                    "知道了", null, null);
            return;
        }

        // Last resort: let host launch via monkey
        KfbBridge.sendCmd("launch " + pkg);
    }

    private void startOnlineUpdateFlow() {
        Map<String, String> st = KfbBridge.readStatus(this);
        wifiOn = "1".equals(st.get("wifi"));
        updateBottomButtons();
        if (!wifiOn) {
            FlatUi.showFlatConfirmDialog(this, "检查在线更新",
                    "当前 Wi-Fi 已关闭，请先点底部「Wi-Fi 关」开启网络后再检查更新。",
                    "知道了", null, null);
            return;
        }
        showOtaDialog(st.get("version"));
    }

    private void showOtaDialog(final String curVerHint) {
        final Dialog dlg = new Dialog(this);
        dlg.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dlg.setCanceledOnTouchOutside(false);

        int pad = FlatUi.dp(this, 18);
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.WHITE);
        bg.setStroke(FlatUi.dp(this, 2), Color.BLACK);
        box.setBackground(bg);
        box.setPadding(pad, pad, pad, pad);

        final TextView tvTitle = new TextView(this);
        tvTitle.setText("在线更新" + (curVerHint != null && !curVerHint.isEmpty() ? "  (当前 v" + curVerHint + ")" : ""));
        tvTitle.setTextColor(Color.BLACK);
        tvTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        tvTitle.setTypeface(Typeface.DEFAULT_BOLD);
        tvTitle.getPaint().setFakeBoldText(true);
        box.addView(tvTitle);
        box.addView(FlatUi.makeDivider(this, 10));

        final TextView tvMsg = new TextView(this);
        tvMsg.setText("正在连接服务器检查最新版本，请稍候...");
        tvMsg.setTextColor(Color.BLACK);
        tvMsg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        tvMsg.setLineSpacing(FlatUi.dp(this, 4), 1.0f);
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        mlp.bottomMargin = FlatUi.dp(this, 16);
        box.addView(tvMsg, mlp);

        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        final TextView btnClose = FlatUi.makeBtn(this, "关闭", false);
        final TextView btnAct = FlatUi.makeBtn(this, "立即更新", true);
        btnAct.setVisibility(View.GONE);
        LinearLayout.LayoutParams b1 = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        LinearLayout.LayoutParams b2 = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        b2.leftMargin = FlatUi.dp(this, 10);
        btnRow.addView(btnClose, b1);
        btnRow.addView(btnAct, b2);
        box.addView(btnRow);

        dlg.setContentView(box);
        Window w = dlg.getWindow();
        if (w != null) {
            w.setBackgroundDrawableResource(android.R.color.transparent);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.width = (int) (getResources().getDisplayMetrics().widthPixels * 0.86f);
            lp.windowAnimations = 0;
            w.setAttributes(lp);
        }

        final String[] curNonce = new String[]{String.valueOf(System.currentTimeMillis())};
        final int[] pollCount = new int[]{0};
        final Runnable[] pollerRef = new Runnable[1];

        btnClose.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });
        btnAct.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                btnAct.setVisibility(View.GONE);
                btnClose.setEnabled(false);
                btnClose.setText("更新中...");
                tvMsg.setText("正在下载升级包并校验 SHA-256，请勿断电或退出...");
                curNonce[0] = String.valueOf(System.currentTimeMillis());
                pollCount[0] = 0;
                KfbBridge.sendCmd("doupdate " + curNonce[0]);
                mHandler.removeCallbacks(pollerRef[0]);
                mHandler.postDelayed(pollerRef[0], 900L);
            }
        });

        pollerRef[0] = new Runnable() {
            @Override
            public void run() {
                if (isFinishing() || !dlg.isShowing()) return;
                pollCount[0]++;
                Map<String, String> st = KfbBridge.readOtaState();
                String nonce = st.get("nonce");
                String state = st.get("state");
                if (curNonce[0].equals(nonce) && state != null) {
                    String cur = st.get("cur");
                    String latest = st.get("latest");
                    String msg = st.get("msg");
                    String notes = st.get("notes");
                    if ("checking".equals(state) || "downloading".equals(state)
                            || "verifying".equals(state) || "applying".equals(state)) {
                        if (msg != null && !msg.isEmpty()) tvMsg.setText(msg);
                        mHandler.postDelayed(this, 900L);
                        return;
                    }
                    if ("restarting".equals(state)) {
                        tvMsg.setText(msg != null && !msg.isEmpty() ? msg : "更新完成，正在自动重启 kinadriod...");
                        btnClose.setEnabled(false);
                        btnAct.setVisibility(View.GONE);
                        return;
                    }
                    if ("available".equals(state)) {
                        tvTitle.setText("发现新版本 v" + latest);
                        String body = "当前版本：v" + (cur != null ? cur : "?")
                                + "  →  最新版本：v" + latest + "\n\n"
                                + "更新内容：\n" + (notes != null && !notes.isEmpty() ? notes.replace("\\n", "\n") : "常规优化与修复")
                                + "\n\n仅下载约 170 KB 升级包，自动保留所有已装软件、字体和壁纸，更新后将自动重启。";
                        tvMsg.setText(body);
                        btnClose.setEnabled(true);
                        btnClose.setText("稍后");
                        btnAct.setVisibility(View.VISIBLE);
                        return;
                    }
                    if ("up_to_date".equals(state)) {
                        tvMsg.setText(msg != null && !msg.isEmpty() ? msg : "当前已是最新版本。");
                        btnClose.setEnabled(true);
                        btnClose.setText("知道了");
                        btnAct.setVisibility(View.GONE);
                        return;
                    }
                    if ("error".equals(state)) {
                        tvMsg.setText(msg != null && !msg.isEmpty() ? msg : "检查更新失败，请稍后重试。");
                        btnClose.setEnabled(true);
                        btnClose.setText("关闭");
                        btnAct.setVisibility(View.GONE);
                        return;
                    }
                }
                if (pollCount[0] >= 75) {
                    tvMsg.setText("连接超时，请检查 Wi-Fi 网络后重试。");
                    btnClose.setEnabled(true);
                    btnClose.setText("关闭");
                    return;
                }
                mHandler.postDelayed(this, 900L);
            }
        };

        dlg.setOnDismissListener(new DialogInterface.OnDismissListener() {
            @Override public void onDismiss(DialogInterface d) {
                mHandler.removeCallbacks(pollerRef[0]);
            }
        });

        dlg.show();
        KfbBridge.sendCmd("checkupdate " + curNonce[0]);
        mHandler.postDelayed(pollerRef[0], 900L);
    }

    private void setLight(int lv, boolean commit) {
        lightLevel = Math.max(0, Math.min(lightMax, lv));
        lightBar.setLevel(lightLevel);
        long now = System.currentTimeMillis();
        if (commit || now - lastLightSendMs >= 120L) {
            lastLightSendMs = now;
            KfbBridge.sendCmd("light " + lightLevel);
        }
    }

    private void addEqual(LinearLayout row, TextView... views) {
        for (int i = 0; i < views.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
            if (i > 0) lp.leftMargin = FlatUi.dp(this, 8);
            row.addView(views[i], lp);
        }
    }

    private int parseInt(String s, int def) {
        if (s == null) return def;
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }

    private boolean isUserUnlockedSafe() {
        try {
            UserManager um = (UserManager) getSystemService(Context.USER_SERVICE);
            return um == null || um.isUserUnlocked();
        } catch (Exception ignored) {
            return true;
        }
    }

    private void registerUnlock() {
        if (mUnlockReceiver != null) return;
        mUnlockReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                unregisterUnlock();
                if (!isFinishing()) refreshAll();
            }
        };
        try {
            registerReceiver(mUnlockReceiver, new IntentFilter(Intent.ACTION_USER_UNLOCKED));
        } catch (Exception ignored) {
            mUnlockReceiver = null;
        }
    }

    private void unregisterUnlock() {
        if (mUnlockReceiver != null) {
            try { unregisterReceiver(mUnlockReceiver); } catch (Exception ignored) {}
            mUnlockReceiver = null;
        }
    }
}
