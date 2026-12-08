package com.veradroid.mini;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.os.BatteryManager;
import android.os.FileObserver;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.TextView;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.Map;

/**
 * Ultra-light semi-transparent top-right clock + battery HUD overlay.
 * - Zero extra Android process (lives inside MiniStub).
 * - Zero extra polling timers (updates solely via existing ACTION_TIME_TICK + ACTION_BATTERY_CHANGED).
 * - 100% click-through (FLAG_NOT_TOUCHABLE | FLAG_NOT_FOCUSABLE) so it never blocks WeRead/EinkBro taps.
 * - Auto-hides on kinadriod desktop (which already shows header clock/battery) and shows inside apps.
 */
final class CornerHud {
    private static Context appCtx;
    private static WindowManager wm;
    private static TextView view;
    private static BroadcastReceiver receiver;
    private static boolean enabled = true;
    private static boolean onDesktop = true;
    private static int lastBat = -1;
    private static boolean lastCharging = false;
    private static FileObserver panelObserver;
    private static long lastPanelTriggerMs = 0L;
    private static String lastPanelToken = "";
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

    private CornerHud() {}

    static synchronized void init(Context ctx) {
        if (ctx == null) return;
        appCtx = ctx.getApplicationContext();
        ensurePanelObserver();
        QuickPanelOverlay.prewarm(appCtx);
        Map<String, String> set = KfbBridge.readSettings();
        enabled = !"0".equals(set.get("HUD_CORNER"));
        readInitialBattery();
        syncVisibility();
    }

    /**
     * Zero-CPU Linux inotify listener on /dev/kfb/ctl/panel.req so top-swipe opens MiniPanelActivity
     * directly in-process (~0.2s) without spawning a temporary `am start` JVM.
     */
    private static void ensurePanelObserver() {
        if (panelObserver != null) return;
        try {
            File ctlDir = new File("/dev/kfb/ctl");
            if (!ctlDir.isDirectory()) return;
            panelObserver = new FileObserver(ctlDir.getAbsolutePath(),
                    FileObserver.MOVED_TO | FileObserver.CLOSE_WRITE | FileObserver.CREATE) {
                @Override
                public void onEvent(int event, String path) {
                    if (!"panel.req".equals(path)) return;
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            handlePanelRequest();
                        }
                    });
                }
            };
            panelObserver.startWatching();
        } catch (Throwable ignored) {
            panelObserver = null;
        }
    }

    private static void handlePanelRequest() {
        if (appCtx == null) return;
        String token = readTrimmed(new File("/dev/kfb/ctl/panel.req"));
        long now = System.currentTimeMillis();
        if (!token.isEmpty() && token.equals(lastPanelToken)) return;
        if (now - lastPanelTriggerMs < 350L) return;
        lastPanelTriggerMs = now;
        lastPanelToken = token;
        if (!token.isEmpty()) {
            writeAck(token);
        }
        // Zero-latency direct WindowManager overlay (<30ms, zero ActivityManager / WeRead pause / screenshot!)
        if (QuickPanelOverlay.toggle(appCtx)) {
            return;
        }
        try {
            Intent i = new Intent(appCtx, MiniPanelActivity.class);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                    | Intent.FLAG_ACTIVITY_SINGLE_TOP
                    | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                    | Intent.FLAG_ACTIVITY_NO_ANIMATION);
            appCtx.startActivity(i);
        } catch (Throwable ignored) {}
    }

    private static String readTrimmed(File f) {
        BufferedReader br = null;
        try {
            if (!f.exists()) return "";
            br = new BufferedReader(new FileReader(f));
            String s = br.readLine();
            return s != null ? s.trim() : "";
        } catch (Throwable ignored) {
            return "";
        } finally {
            if (br != null) try { br.close(); } catch (Throwable ignored) {}
        }
    }

    private static void writeAck(String token) {
        FileOutputStream fos = null;
        try {
            File ack = new File("/dev/kfb/home/panel.ack");
            fos = new FileOutputStream(ack, false);
            fos.write((token + "\n").getBytes("UTF-8"));
            fos.flush();
        } catch (Throwable ignored) {
        } finally {
            if (fos != null) try { fos.close(); } catch (Throwable ignored) {}
        }
    }

    static synchronized void setOnDesktop(Context ctx, boolean desktop) {
        if (appCtx == null && ctx != null) init(ctx);
        onDesktop = desktop;
        if (!desktop) {
            Map<String, String> set = KfbBridge.readSettings();
            enabled = !"0".equals(set.get("HUD_CORNER"));
        }
        syncVisibility();
    }

    static synchronized void setEnabled(Context ctx, boolean en) {
        if (appCtx == null && ctx != null) appCtx = ctx.getApplicationContext();
        enabled = en;
        syncVisibility();
    }

    static synchronized boolean isEnabled() {
        return enabled;
    }

    private static void syncVisibility() {
        boolean wantShow = enabled && !onDesktop;
        if (wantShow) {
            ensureAttached();
            updateText();
            if (view != null) view.setVisibility(View.VISIBLE);
        } else {
            detach();
        }
    }

    private static void ensureAttached() {
        if (appCtx == null) return;
        if (view != null) return;
        try {
            wm = (WindowManager) appCtx.getSystemService(Context.WINDOW_SERVICE);
            if (wm == null) return;

            TextView tv = new TextView(appCtx);
            tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
            tv.setTextColor(Color.argb(230, 16, 16, 16));
            tv.setBackgroundColor(Color.argb(195, 255, 255, 255));
            tv.setSingleLine(true);
            tv.setIncludeFontPadding(false);
            int px = FlatUi.dp(appCtx, 7);
            int py = FlatUi.dp(appCtx, 2);
            tv.setPadding(px, py, px, py);

            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_SYSTEM_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT);
            lp.gravity = Gravity.TOP | Gravity.RIGHT;
            lp.x = FlatUi.dp(appCtx, 8);
            lp.y = FlatUi.dp(appCtx, 4);

            boolean added = false;
            int[] types = new int[] {
                    WindowManager.LayoutParams.TYPE_SYSTEM_OVERLAY,
                    WindowManager.LayoutParams.TYPE_SYSTEM_ALERT,
                    WindowManager.LayoutParams.TYPE_PHONE,
                    WindowManager.LayoutParams.TYPE_TOAST
            };
            for (int i = 0; i < types.length && !added; i++) {
                try {
                    lp.type = types[i];
                    wm.addView(tv, lp);
                    added = true;
                } catch (Throwable t1) {
                    android.util.Log.w("CornerHud", "addView type=" + types[i] + " failed: " + t1);
                }
            }
            if (!added) return;
            view = tv;
            registerReceivers();
        } catch (Throwable ignored) {
            view = null;
        }
    }

    private static void detach() {
        unregisterReceivers();
        if (view != null && wm != null) {
            try { wm.removeViewImmediate(view); } catch (Throwable ignored) {}
        }
        view = null;
    }

    private static void registerReceivers() {
        if (appCtx == null || receiver != null) return;
        receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (intent == null) return;
                String act = intent.getAction();
                if (Intent.ACTION_BATTERY_CHANGED.equals(act)) {
                    parseBatteryIntent(intent);
                }
                updateText();
            }
        };
        IntentFilter f = new IntentFilter();
        f.addAction(Intent.ACTION_TIME_TICK);
        f.addAction(Intent.ACTION_TIME_CHANGED);
        f.addAction(Intent.ACTION_BATTERY_CHANGED);
        try {
            Intent sticky = appCtx.registerReceiver(receiver, f);
            if (sticky != null) parseBatteryIntent(sticky);
        } catch (Throwable ignored) {
            receiver = null;
        }
    }

    private static void unregisterReceivers() {
        if (appCtx != null && receiver != null) {
            try { appCtx.unregisterReceiver(receiver); } catch (Throwable ignored) {}
        }
        receiver = null;
    }

    private static void readInitialBattery() {
        if (appCtx == null) return;
        try {
            Intent b = appCtx.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (b != null) parseBatteryIntent(b);
        } catch (Throwable ignored) {}
        if (lastBat < 0) {
            Map<String, String> st = KfbBridge.readStatus(appCtx);
            String bs = st.get("battery");
            if (bs != null) {
                try { lastBat = Integer.parseInt(bs.trim()); } catch (Throwable ignored) {}
            }
            lastCharging = "1".equals(st.get("charging"));
        }
    }

    private static void parseBatteryIntent(Intent b) {
        int lv = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int sc = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
        if (lv >= 0 && sc > 0) {
            lastBat = Math.min(100, lv * 100 / sc);
        }
        int st = b.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
        lastCharging = (st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_FULL);
    }

    private static void updateText() {
        if (view == null) return;
        String t = new SimpleDateFormat("HH:mm", Locale.US).format(new Date());
        String batStr = lastBat >= 0 ? (lastBat + "%" + (lastCharging ? "+" : "")) : "";
        String txt = batStr.isEmpty() ? t : (t + " · " + batStr);
        if (!txt.equals(view.getText().toString())) {
            view.setText(txt);
        }
    }
}
