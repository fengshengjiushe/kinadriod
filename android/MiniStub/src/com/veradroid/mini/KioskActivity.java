package com.veradroid.mini;

import android.app.Activity;
import android.app.Dialog;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.UserManager;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.TextUtils;
import android.text.style.RelativeSizeSpan;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Minimalist Newspaper E-Ink Desktop (HOME Launcher) — 0% extra idle battery.
 * - Optional desktop wallpaper background (from kinadriod/screensaver/)
 * - Fixed minimalist header with 4 borderless icon+caption actions (应用 / 更新 / 面板 / Kindle)
 * - 6 customizable, toggleable, reorderable cards with per-card solid/transparent background:
 *     recentonly (5-book CoverFlow), apps (dual recent + all apps), stats (reading duration),
 *     clock (centered clock + centered divider + monthly calendar), timeonly (standalone clock),
 *     motto (centered bold system-font offline Chinese poems or custom sentence)
 * - Event-driven minute clock updates (ACTION_TIME_TICK registered ONLY while desktop is foreground)
 */
public class KioskActivity extends Activity {
    private static final File INSTALLING_FLAG = new File("/dev/kfb/ctl/installing.apk");
    private static final File STAGING_APK = new File("/data/local/tmp/vdinst.apk");
    private static final File AOT_BUSY_FILE = new File("/dev/kfb/ctl/aot.busy");

    private static final String[] CN_WEEK = new String[] {
        "", "星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"
    };
    private static final String[] CN_MONTH = new String[] {
        "一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"
    };

    private static WeakReference<KioskActivity> activeRef;

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private BroadcastReceiver mUnlockReceiver;
    private BroadcastReceiver mTickReceiver;

    private ImageView bgImageView;
    private TextView txtTitle;
    private TextView txtBattery;
    private TextView txtMeta;
    private LinearLayout cardsContainer;
    private LinearLayout allAppsOverlay;
    private TextView txtAllAppsHeader;
    private LinearLayout allAppsGrid;

    // Live references updated on minute tick without full rebuild
    private TextView liveClockDigits;
    private TextView liveClockDate;
    private TextView liveClockYearMonth;
    private TextView liveSoloDigits;
    private TextView liveSoloDate;
    private CalendarGridView liveCalView;
    private TextView liveMottoText;
    private TextView liveMottoAuthor;

    // Cached bitmaps (zero redundant decode, recycled safely)
    private String loadedBgName = null;
    private Bitmap loadedBgBmp = null;
    private long loadedPreviewMtime = -1L;
    private Bitmap loadedPreviewBmp = null;
    private Bitmap[] sideBookBmps = new Bitmap[4];
    private boolean sideBooksLoaded = false;
    private String loadedWeReadSig = "";
    private Bitmap[] weReadCoverBmps = new Bitmap[5];
    private String weReadCurrentTitle = "";

    private String homeTitle = "kinadriod";
    private String customMotto = "";
    private int poemIdx = 0;
    private boolean lastBusyState = false;
    private String lastLayoutSig = "";
    private String lastStatsSig = "";

    private final Runnable mBusyPollTask = new Runnable() {
        @Override
        public void run() {
            if (!isFinishing() && lastBusyState) {
                refreshAll(false);
                if (lastBusyState) {
                    mHandler.postDelayed(this, 3000L);
                }
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        overridePendingTransition(0, 0);
        poemIdx = (int) (Math.abs(System.nanoTime() ^ System.currentTimeMillis()) % PoemLibrary.POEMS.length);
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
        KfbBridge.consumePendingFbSnapshot(this);
        KfbBridge.writeFg("com.veradroid.mini");
        KfbBridge.sendCmd("onhome");
        registerTickReceiver();
        refreshAll(true);
        mHandler.postDelayed(new Runnable() {
            @Override public void run() {
                if (!isFinishing()) refreshAll(false);
            }
        }, 320L);
        mHandler.postDelayed(new Runnable() {
            @Override public void run() {
                if (!isFinishing()) refreshAll(false);
            }
        }, 1800L);
        mHandler.postDelayed(new Runnable() {
            @Override public void run() {
                if (!isFinishing() && weReadCoverBmps[0] == null) refreshAll(false);
            }
        }, 4500L);
    }

    @Override
    protected void onPause() {
        unregisterTickReceiver();
        mHandler.removeCallbacks(mBusyPollTask);
        super.onPause();
    }

    @Override
    protected void onStop() {
        super.onStop();
        CornerHud.setOnDesktop(this, false);
    }

    @Override
    protected void onDestroy() {
        unregisterTickReceiver();
        unregisterUnlock();
        mHandler.removeCallbacksAndMessages(null);
        recycleBitmaps();
        super.onDestroy();
    }

    @Override
    public void onBackPressed() {
        if (allAppsOverlay != null && allAppsOverlay.getVisibility() == View.VISIBLE) {
            allAppsOverlay.setVisibility(View.GONE);
        }
    }

    static void notifyTitleChanged(final String newTitle) {
        final WeakReference<KioskActivity> ref = activeRef;
        final KioskActivity act = ref != null ? ref.get() : null;
        if (act == null || act.isFinishing()) return;
        act.mHandler.post(new Runnable() {
            @Override public void run() {
                if (act.isFinishing() || act.txtTitle == null) return;
                act.homeTitle = (newTitle != null && !newTitle.trim().isEmpty()) ? newTitle.trim() : "kinadriod";
                act.txtTitle.setText(act.homeTitle);
            }
        });
    }

    static void notifyHomeChanged() {
        final WeakReference<KioskActivity> ref = activeRef;
        final KioskActivity act = ref != null ? ref.get() : null;
        if (act == null || act.isFinishing()) return;
        act.mHandler.postDelayed(new Runnable() {
            @Override public void run() {
                if (!act.isFinishing()) {
                    act.sideBooksLoaded = false;
                    act.refreshAll(true);
                }
            }
        }, 260L);
    }

    private static float uiScale(Context ctx) {
        DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
        float wDp = dm.widthPixels / Math.max(1f, dm.density);
        // Baseline: KV 1072px @ 300dpi (~572dp) -> 1.0x; KC 1264px @ 300dpi (~674dp) -> 1.18x (immune to FONT_SCALE!)
        return Math.max(0.92f, Math.min(1.30f, wDp / 572f));
    }

    private static int uiDp(Context ctx, float baseDp) {
        return Math.round(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, baseDp * uiScale(ctx), ctx.getResources().getDisplayMetrics()));
    }

    private static float uiPx(Context ctx, float baseDp) {
        return TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, baseDp * uiScale(ctx), ctx.getResources().getDisplayMetrics());
    }

    private static void setUiTextSize(TextView tv, float baseDp) {
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, baseDp * uiScale(tv.getContext()));
    }

    private void buildUi() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.WHITE);

        // Layer 0: Desktop Background Wallpaper ImageView (configurable opacity, default 30% over pure white)
        bgImageView = new ImageView(this);
        bgImageView.setScaleType(ImageView.ScaleType.CENTER_CROP);
        bgImageView.setImageAlpha(77);
        bgImageView.setVisibility(View.GONE);
        root.addView(bgImageView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        // Layer 1: Main Minimalist Newspaper Desktop Content
        int pad = FlatUi.dp(this, 16);
        LinearLayout mainWrap = new LinearLayout(this);
        mainWrap.setOrientation(LinearLayout.VERTICAL);
        mainWrap.setPadding(pad, FlatUi.dp(this, 14), pad, FlatUi.dp(this, 14));

        // --- Fixed Top Header Bar ---
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        LinearLayout leftBox = new LinearLayout(this);
        leftBox.setOrientation(LinearLayout.VERTICAL);

        LinearLayout titleRow = new LinearLayout(this);
        titleRow.setOrientation(LinearLayout.HORIZONTAL);
        titleRow.setGravity(Gravity.BOTTOM);

        txtTitle = new TextView(this);
        txtTitle.setText("kinadriod");
        txtTitle.setTextColor(Color.BLACK);
        setUiTextSize(txtTitle, 18.5f);
        txtTitle.setTypeface(Typeface.DEFAULT_BOLD);
        txtTitle.getPaint().setFakeBoldText(true);
        txtTitle.setSingleLine(true);
        titleRow.addView(txtTitle);

        txtBattery = new TextView(this);
        txtBattery.setText("");
        txtBattery.setTextColor(Color.rgb(50, 50, 50));
        setUiTextSize(txtBattery, 12.5f);
        txtBattery.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        LinearLayout.LayoutParams batLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        batLp.leftMargin = FlatUi.dp(this, 8);
        titleRow.addView(txtBattery, batLp);
        leftBox.addView(titleRow);

        txtMeta = new TextView(this);
        txtMeta.setTextColor(Color.rgb(50, 50, 50));
        setUiTextSize(txtMeta, 11f);
        txtMeta.setSingleLine(true);
        LinearLayout.LayoutParams metaLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        metaLp.topMargin = FlatUi.dp(this, 2);
        leftBox.addView(txtMeta, metaLp);

        header.addView(leftBox, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));

        // Right 4 borderless icon + small caption actions
        LinearLayout actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        actions.setGravity(Gravity.CENTER_VERTICAL);

        actions.addView(makeHeaderAction(FlatUi.HeaderIconView.KIND_APPS, "应用", new View.OnClickListener() {
            @Override public void onClick(View v) { showAllAppsOverlay(); }
        }));
        actions.addView(makeHeaderAction(FlatUi.HeaderIconView.KIND_UPDATE, "更新", new View.OnClickListener() {
            @Override public void onClick(View v) { startOnlineUpdateFlow(); }
        }));
        actions.addView(makeHeaderAction(FlatUi.HeaderIconView.KIND_PANEL, "面板", new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (QuickPanelOverlay.show(KioskActivity.this)) return;
                Intent i = new Intent(KioskActivity.this, MiniPanelActivity.class);
                i.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
                startActivity(i);
                overridePendingTransition(0, 0);
            }
        }));
        actions.addView(makeHeaderAction(FlatUi.HeaderIconView.KIND_KINDLE, "Kindle", new View.OnClickListener() {
            @Override public void onClick(View v) { KfbBridge.sendCmd("exit"); }
        }));

        header.addView(actions);
        mainWrap.addView(header);
        mainWrap.addView(FlatUi.makeDivider(this, 10));

        // --- Dynamic Cards Container inside fillViewport ScrollView (fills screen cleanly, scrolls if 5-6 cards) ---
        ScrollView sv = new ScrollView(this);
        sv.setFillViewport(true);
        sv.setVerticalScrollBarEnabled(false);
        sv.setOverScrollMode(View.OVER_SCROLL_NEVER);

        cardsContainer = new LinearLayout(this);
        cardsContainer.setOrientation(LinearLayout.VERTICAL);
        cardsContainer.setPadding(0, FlatUi.dp(this, 12), 0, 0);
        sv.addView(cardsContainer, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT));

        mainWrap.addView(sv, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1.0f));

        root.addView(mainWrap, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        // Layer 2: Fullscreen All Apps Overlay (hidden by default)
        buildAllAppsOverlay(root);

        setContentView(root);
    }

    private View makeHeaderAction(int iconKind, String label, View.OnClickListener click) {
        final LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER_HORIZONTAL);
        box.setBackgroundColor(Color.TRANSPARENT);
        box.setPadding(FlatUi.dp(this, 7), FlatUi.dp(this, 4), FlatUi.dp(this, 7), FlatUi.dp(this, 4));

        final FlatUi.HeaderIconView iv = new FlatUi.HeaderIconView(this, iconKind);
        int sz = uiDp(this, 22);
        box.addView(iv, new LinearLayout.LayoutParams(sz, sz));

        final TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(Color.BLACK);
        setUiTextSize(tv, 10f);
        tv.setTypeface(Typeface.DEFAULT_BOLD);
        tv.getPaint().setFakeBoldText(true);
        tv.setSingleLine(true);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.topMargin = FlatUi.dp(this, 3);
        box.addView(tv, tlp);

        box.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent ev) {
                int a = ev.getActionMasked();
                if (a == MotionEvent.ACTION_DOWN) {
                    box.setBackgroundColor(Color.BLACK);
                    iv.setInverted(true);
                    tv.setTextColor(Color.WHITE);
                } else if (a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL) {
                    box.setBackgroundColor(Color.TRANSPARENT);
                    iv.setInverted(false);
                    tv.setTextColor(Color.BLACK);
                }
                return false;
            }
        });
        box.setOnClickListener(click);

        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.leftMargin = FlatUi.dp(this, 4);
        box.setLayoutParams(lp);
        return box;
    }

    private void buildAllAppsOverlay(FrameLayout root) {
        int pad = FlatUi.dp(this, 18);
        allAppsOverlay = new LinearLayout(this);
        allAppsOverlay.setOrientation(LinearLayout.VERTICAL);
        allAppsOverlay.setBackgroundColor(Color.WHITE);
        allAppsOverlay.setPadding(pad, FlatUi.dp(this, 16), pad, FlatUi.dp(this, 16));
        allAppsOverlay.setVisibility(View.GONE);
        allAppsOverlay.setClickable(true);

        LinearLayout hdr = new LinearLayout(this);
        hdr.setOrientation(LinearLayout.HORIZONTAL);
        hdr.setGravity(Gravity.CENTER_VERTICAL);

        txtAllAppsHeader = new TextView(this);
        txtAllAppsHeader.setText("全部应用");
        txtAllAppsHeader.setTextColor(Color.BLACK);
        setUiTextSize(txtAllAppsHeader, 17.5f);
        txtAllAppsHeader.setTypeface(Typeface.DEFAULT_BOLD);
        txtAllAppsHeader.getPaint().setFakeBoldText(true);
        hdr.addView(txtAllAppsHeader, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView btnBack = FlatUi.makeBtn(this, "返回首页", false);
        FlatUi.attachPressInvert(this, btnBack);
        setUiTextSize(btnBack, 13.5f);
        btnBack.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 6), FlatUi.dp(this, 12), FlatUi.dp(this, 6));
        btnBack.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { allAppsOverlay.setVisibility(View.GONE); }
        });
        hdr.addView(btnBack);
        allAppsOverlay.addView(hdr);
        allAppsOverlay.addView(FlatUi.makeDivider(this, 10));

        ScrollView sv = new ScrollView(this);
        allAppsGrid = new LinearLayout(this);
        allAppsGrid.setOrientation(LinearLayout.VERTICAL);
        allAppsGrid.setPadding(0, FlatUi.dp(this, 18), 0, FlatUi.dp(this, 12));
        sv.addView(allAppsGrid);
        allAppsOverlay.addView(sv, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1.0f));

        View footLine = new View(this);
        footLine.setBackgroundColor(Color.rgb(180, 180, 180));
        allAppsOverlay.addView(footLine, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, Math.max(1, FlatUi.dp(this, 1))));

        TextView hint = new TextView(this);
        hint.setText("放入 kinadriod/apks/ 文件夹的 APK 会自动安装并显示在此处");
        hint.setTextColor(Color.rgb(90, 90, 90));
        setUiTextSize(hint, 11.5f);
        hint.setGravity(Gravity.CENTER);
        hint.setPadding(0, FlatUi.dp(this, 10), 0, 0);
        allAppsOverlay.addView(hint);

        root.addView(allAppsOverlay, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
    }

    private void showAllAppsOverlay() {
        List<String> apps = KfbBridge.getInstalledUserApps(this);
        boolean installing = isInstallingNow();
        Set<String> busyPkgs = readAotBusyPkgs();
        txtAllAppsHeader.setText("全部应用（" + apps.size() + " 项）");
        allAppsGrid.removeAllViews();
        populateAppGridRows(allAppsGrid, apps, 3, installing, busyPkgs, true);
        allAppsOverlay.setVisibility(View.VISIBLE);
    }

    private void refreshAll(boolean forceRebuild) {
        Map<String, String> st = KfbBridge.readStatus(this);
        Map<String, String> set = KfbBridge.readSettings();

        homeTitle = KfbBridge.getHomeTitle(set);
        String bat = st.get("battery");
        String mem = st.get("memfree_mb");
        String disk = st.get("diskfree_mb");
        txtTitle.setText(homeTitle);
        txtBattery.setText((bat != null ? bat : "?") + "%");
        txtMeta.setText("空余内存 " + (mem != null ? mem : "?") + "MB  ·  剩余空间 " + (disk != null ? disk : "?") + "MB");

        // Update desktop wallpaper & opacity if changed
        String bgName = KfbBridge.getHomeBg(set);
        int bgAlphaPct = KfbBridge.getHomeBgAlpha(set);
        updateWallpaper(bgName, bgAlphaPct);

        // Update cached preview bitmap & real WeRead book covers if changed
        refreshPreviewBitmap();
        refreshWeReadCovers();
        if (!sideBooksLoaded) {
            loadSideBookWallpapers(bgName);
        }

        boolean installing = isInstallingNow();
        Set<String> busyPkgs = readAotBusyPkgs();
        lastBusyState = installing || !busyPkgs.isEmpty();

        List<String> apps = KfbBridge.getInstalledUserApps(this);
        String lastReadPkg = KfbBridge.getLastReadPkg(this, set);
        int cardRadius = KfbBridge.getHomeCardRadius(set);
        boolean cardBorder = KfbBridge.getHomeCardBorder(set);
        int cardAlpha = KfbBridge.getHomeCardAlpha(set);
        List<KfbBridge.CardCfg> cards = KfbBridge.parseHomeCards(set);
        customMotto = KfbBridge.getHomeMotto(set);

        long todayS = KfbBridge.parseLong(st.get("read_today_s"), 0L);
        long weekS = KfbBridge.parseLong(st.get("read_week_s"), 0L);
        long totalS = KfbBridge.parseLong(st.get("read_total_s"), 0L);

        String layoutSig = bgName + "|" + cardRadius + "|" + cardBorder + "|" + cardAlpha + "|"
                + KfbBridge.encodeHomeCards(cards) + "|" + lastReadPkg + "|" + customMotto + "|"
                + apps.size() + "|" + loadedPreviewMtime + "|" + loadedWeReadSig + "|" + lastBusyState;
        String statsSig = todayS + "|" + weekS + "|" + totalS;

        if (forceRebuild || !layoutSig.equals(lastLayoutSig) || !statsSig.equals(lastStatsSig)) {
            lastLayoutSig = layoutSig;
            lastStatsSig = statsSig;
            rebuildCards(cards, cardRadius, cardBorder, cardAlpha, apps, lastReadPkg,
                    todayS, weekS, totalS, installing, busyPkgs);
        } else {
            updateClockAndMottoText();
        }

        mHandler.removeCallbacks(mBusyPollTask);
        if (lastBusyState) {
            mHandler.postDelayed(mBusyPollTask, 3000L);
        }
    }

    private void updateWallpaper(String bgName, int bgAlphaPct) {
        if (bgName == null) bgName = "";
        int a = Math.max(0, Math.min(255, Math.round(bgAlphaPct * 255f / 100f)));
        bgImageView.setImageAlpha(a);
        if (bgName.equals(loadedBgName)) {
            if (loadedBgBmp != null) bgImageView.invalidate();
            return;
        }
        loadedBgName = bgName;
        if (loadedBgBmp != null) {
            bgImageView.setImageDrawable(null);
            loadedBgBmp.recycle();
            loadedBgBmp = null;
        }
        if (bgName.isEmpty()) {
            bgImageView.setVisibility(View.GONE);
            return;
        }
        File f = KfbBridge.resolveWallpaperFile(bgName);
        if (f == null) {
            bgImageView.setVisibility(View.GONE);
            return;
        }
        DisplayMetrics dm = getResources().getDisplayMetrics();
        int reqW = Math.min(720, Math.max(360, dm.widthPixels));
        int reqH = Math.min(960, Math.max(480, dm.heightPixels));
        Bitmap bmp = KfbBridge.decodeSampledBitmap(f, reqW, reqH);
        if (bmp != null) {
            loadedBgBmp = bmp;
            bgImageView.setImageBitmap(bmp);
            bgImageView.setVisibility(View.VISIBLE);
        } else {
            bgImageView.setVisibility(View.GONE);
        }
    }

    private void refreshPreviewBitmap() {
        File f = KfbBridge.getLastPreviewFile(this);
        long mt = (f != null && f.isFile()) ? f.lastModified() : -1L;
        if (mt == loadedPreviewMtime) return;
        loadedPreviewMtime = mt;
        if (loadedPreviewBmp != null) {
            loadedPreviewBmp.recycle();
            loadedPreviewBmp = null;
        }
        if (mt > 0L) {
            loadedPreviewBmp = KfbBridge.loadLastPreviewBitmap(this);
        }
    }

    private void refreshWeReadCovers() {
        String sig = KfbBridge.getWeReadBooksSig();
        if (sig.equals(loadedWeReadSig)) return;
        loadedWeReadSig = sig;
        for (int i = 0; i < weReadCoverBmps.length; i++) {
            if (weReadCoverBmps[i] != null) {
                weReadCoverBmps[i].recycle();
                weReadCoverBmps[i] = null;
            }
        }
        weReadCurrentTitle = "";
        List<KfbBridge.WeReadBook> books = KfbBridge.readWeReadBooks();
        for (int i = 0; i < books.size(); i++) {
            KfbBridge.WeReadBook b = books.get(i);
            if (b.slot == 0 && b.title != null && !b.title.isEmpty()) {
                weReadCurrentTitle = b.title;
            }
            if (b.hasCover && b.slot >= 0 && b.slot < weReadCoverBmps.length) {
                File cf = KfbBridge.getWeReadCoverFile(b.slot);
                if (cf != null) {
                    int reqW = (b.slot == 0) ? 240 : 160;
                    int reqH = (b.slot == 0) ? 320 : 214;
                    weReadCoverBmps[b.slot] = KfbBridge.decodeSampledBitmap(cf, reqW, reqH);
                }
            }
        }
    }

    private void loadSideBookWallpapers(String excludeBg) {
        for (int i = 0; i < sideBookBmps.length; i++) {
            if (sideBookBmps[i] != null) {
                sideBookBmps[i].recycle();
                sideBookBmps[i] = null;
            }
        }
        sideBooksLoaded = true;
        List<String> all = FlatUi.listWallpapers();
        if (all.isEmpty()) return;
        List<String> pool = new ArrayList<String>();
        for (int i = 0; i < all.size(); i++) {
            String fn = all.get(i);
            if (all.size() > 4 && fn.equals(excludeBg)) continue;
            pool.add(fn);
        }
        Collections.shuffle(pool);
        for (int i = 0; i < 4; i++) {
            String fn = pool.get(i % pool.size());
            File f = KfbBridge.resolveWallpaperFile(fn);
            if (f != null) {
                sideBookBmps[i] = KfbBridge.decodeSampledBitmap(f, 140, 188);
            }
        }
    }

    private void recycleBitmaps() {
        if (bgImageView != null) bgImageView.setImageDrawable(null);
        if (loadedBgBmp != null) { loadedBgBmp.recycle(); loadedBgBmp = null; }
        if (loadedPreviewBmp != null) { loadedPreviewBmp.recycle(); loadedPreviewBmp = null; }
        for (int i = 0; i < sideBookBmps.length; i++) {
            if (sideBookBmps[i] != null) { sideBookBmps[i].recycle(); sideBookBmps[i] = null; }
        }
        for (int i = 0; i < weReadCoverBmps.length; i++) {
            if (weReadCoverBmps[i] != null) { weReadCoverBmps[i].recycle(); weReadCoverBmps[i] = null; }
        }
    }

    private void applyCardBg(View v, boolean solid, int radiusDp, boolean border, int alphaPct) {
        if (!solid) {
            v.setBackgroundColor(Color.TRANSPARENT);
            return;
        }
        // When no desktop wallpaper is set, force 100% pure opaque white (#FFFFFF) so E-Ink never grays out
        boolean hasBg = loadedBgName != null && !loadedBgName.isEmpty() && loadedBgBmp != null;
        int effAlpha = hasBg ? Math.max(0, Math.min(100, alphaPct)) : 100;
        int a = Math.round(effAlpha * 255f / 100f);
        float radiusPx = radiusDp > 0 ? FlatUi.dp(this, radiusDp) : 0f;
        float strokePx = border ? Math.max(2f, Math.round(FlatUi.dp(this, 2) * 0.85f)) : 0f;
        v.setBackground(new CardBgDrawable(Color.argb(a, 255, 255, 255), Color.rgb(17, 17, 17), radiusPx, strokePx));
    }

    /**
     * Exact full-bleed rounded card background drawable (fills 100% flush to the stroke with zero padding inset).
     */
    private static final class CardBgDrawable extends android.graphics.drawable.Drawable {
        private final Paint pFill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float radius;
        private final float strokeW;
        private final RectF rf = new RectF();

        CardBgDrawable(int fillColor, int strokeColor, float radiusPx, float strokePx) {
            this.radius = radiusPx;
            this.strokeW = strokePx;
            pFill.setStyle(Paint.Style.FILL);
            pFill.setColor(fillColor);
            pStroke.setStyle(Paint.Style.STROKE);
            pStroke.setColor(strokeColor);
            pStroke.setStrokeWidth(strokePx);
        }

        @Override
        public void draw(Canvas c) {
            Rect b = getBounds();
            if (b.width() <= 0 || b.height() <= 0) return;
            float half = strokeW / 2f;
            rf.set(b.left + half, b.top + half, b.right - half, b.bottom - half);
            if (radius > 0f) {
                c.drawRoundRect(rf, radius, radius, pFill);
                if (strokeW > 0f) c.drawRoundRect(rf, radius, radius, pStroke);
            } else {
                c.drawRect(rf, pFill);
                if (strokeW > 0f) c.drawRect(rf, pStroke);
            }
        }

        @Override public void setAlpha(int alpha) {}
        @Override public void setColorFilter(android.graphics.ColorFilter cf) {}
        @Override public int getOpacity() { return android.graphics.PixelFormat.TRANSLUCENT; }
    }

    private void rebuildCards(List<KfbBridge.CardCfg> cards, int radiusDp, boolean border, int alphaPct,
                              List<String> apps, final String lastReadPkg,
                              long todayS, long weekS, long totalS,
                              boolean installing, Set<String> busyPkgs) {
        cardsContainer.removeAllViews();
        liveClockDigits = null;
        liveClockDate = null;
        liveClockYearMonth = null;
        liveSoloDigits = null;
        liveSoloDate = null;
        liveCalView = null;
        liveMottoText = null;
        liveMottoAuthor = null;

        // Installing / AOT busy notice banner if active
        if (lastBusyState) {
            TextView banner = new TextView(this);
            banner.setText(installing
                    ? "正在安装新应用，完成后将自动加速优化，请稍候..."
                    : "正在为新应用进行原生加速优化（完成后自动解锁），请稍候...");
            banner.setTextColor(Color.BLACK);
            banner.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            banner.setTypeface(Typeface.DEFAULT_BOLD);
            banner.setPadding(FlatUi.dp(this, 10), FlatUi.dp(this, 7), FlatUi.dp(this, 10), FlatUi.dp(this, 7));
            applyCardBg(banner, true, 0, true, 98);
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            blp.bottomMargin = FlatUi.dp(this, 10);
            cardsContainer.addView(banner, blp);
        }

        DisplayMetrics dm = getResources().getDisplayMetrics();
        int topCardH = Math.max(uiDp(this, 240), Math.min(uiDp(this, 340), Math.round(dm.heightPixels * 0.37f)));
        int clockCardH = Math.max(uiDp(this, 148), Math.min(uiDp(this, 200), Math.round(dm.heightPixels * 0.215f)));
        int soloCardH = Math.max(uiDp(this, 132), Math.min(uiDp(this, 180), Math.round(dm.heightPixels * 0.195f)));
        int minGapPx = FlatUi.dp(this, 10);
        int added = 0;

        for (int i = 0; i < cards.size(); i++) {
            KfbBridge.CardCfg cfg = cards.get(i);
            if (!cfg.visible) continue;

            View cardView = null;
            LinearLayout.LayoutParams lp = null;

            if ("recentonly".equals(cfg.id)) {
                cardView = buildRecentCoverFlowCard(cfg.solid, radiusDp, border, alphaPct, lastReadPkg);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            } else if ("apps".equals(cfg.id)) {
                cardView = buildDualAppsCard(cfg.solid, radiusDp, border, alphaPct, apps, lastReadPkg, installing, busyPkgs);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, topCardH);
            } else if ("stats".equals(cfg.id)) {
                cardView = buildStatsCard(cfg.solid, radiusDp, border, alphaPct, todayS, weekS, totalS);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            } else if ("clock".equals(cfg.id)) {
                cardView = buildClockCalendarCard(cfg.solid, radiusDp, border, alphaPct);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, clockCardH);
            } else if ("timeonly".equals(cfg.id)) {
                cardView = buildStandaloneClockCard(cfg.solid, radiusDp, border, alphaPct);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, soloCardH);
            } else if ("motto".equals(cfg.id)) {
                cardView = buildMottoCard(cfg.solid, radiusDp, border, alphaPct);
                lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            }

            if (cardView != null && lp != null) {
                if (added > 0) {
                    View spacer = new View(this);
                    cardsContainer.addView(spacer, new LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT, minGapPx, 1.0f));
                }
                cardsContainer.addView(cardView, lp);
                added++;
            }
        }
        updateClockAndMottoText();
    }

    // --- CARD 1b (Default ON): 5-Book Layered CoverFlow Bookstack ---
    private View buildRecentCoverFlowCard(boolean solid, int radiusDp, boolean border, int alphaPct,
                                          final String lastReadPkg) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setGravity(Gravity.CENTER_HORIZONTAL);
        card.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 12), FlatUi.dp(this, 12), FlatUi.dp(this, 10));
        applyCardBg(card, solid, radiusDp, border, alphaPct);

        // Map chronological WeRead book covers to 5-book CoverFlow (falls back to page preview + wallpapers):
        // Center = #0 (currently reading), Mid-Left = #1 (previous book), Mid-Right = #2, Far-Left = #3, Far-Right = #4
        Bitmap centerCover = (weReadCoverBmps[0] != null) ? weReadCoverBmps[0] : loadedPreviewBmp;
        Bitmap[] slotSides = new Bitmap[] {
            weReadCoverBmps[3] != null ? weReadCoverBmps[3] : sideBookBmps[0],
            weReadCoverBmps[4] != null ? weReadCoverBmps[4] : sideBookBmps[1],
            weReadCoverBmps[1] != null ? weReadCoverBmps[1] : sideBookBmps[2],
            weReadCoverBmps[2] != null ? weReadCoverBmps[2] : sideBookBmps[3]
        };
        CoverFlowBookView cf = new CoverFlowBookView(this, centerCover, slotSides);
        card.addView(cf, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        String appName = (lastReadPkg != null && !lastReadPkg.isEmpty())
                ? KfbBridge.getAppLabel(this, lastReadPkg) : "尚未安装应用";
        String displayTitle;
        if (weReadCurrentTitle != null && !weReadCurrentTitle.isEmpty()
                && (KfbBridge.PKG_WEREAD.equals(lastReadPkg) || lastReadPkg == null || lastReadPkg.isEmpty())) {
            displayTitle = "《" + weReadCurrentTitle + "》";
        } else if (lastReadPkg != null && !lastReadPkg.isEmpty()) {
            displayTitle = appName + " · 继续阅读";
        } else {
            displayTitle = "点右上角「应用」或放入 APK";
        }
        TextView tvTitle = new TextView(this);
        tvTitle.setText(displayTitle);
        tvTitle.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(tvTitle, 14.5f);
        tvTitle.setTypeface(Typeface.DEFAULT_BOLD);
        tvTitle.getPaint().setFakeBoldText(true);
        tvTitle.setGravity(Gravity.CENTER);
        tvTitle.setSingleLine(true);
        tvTitle.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.topMargin = FlatUi.dp(this, 8);
        card.addView(tvTitle, tlp);

        card.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (lastReadPkg != null && !lastReadPkg.isEmpty()) {
                    openApp(lastReadPkg);
                } else {
                    showAllAppsOverlay();
                }
            }
        });
        return card;
    }

    // --- CARD 1a (Optional): Dual Panel Recent Preview (4/12) + All Apps (8/12) ---
    private View buildDualAppsCard(boolean solid, int radiusDp, boolean border, int alphaPct,
                                   List<String> apps, final String lastReadPkg,
                                   boolean installing, Set<String> busyPkgs) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);

        // Left: Slim Recent Reading Card (4/12)
        LinearLayout left = new LinearLayout(this);
        left.setOrientation(LinearLayout.VERTICAL);
        left.setPadding(FlatUi.dp(this, 8), FlatUi.dp(this, 8), FlatUi.dp(this, 8), FlatUi.dp(this, 8));
        applyCardBg(left, solid, radiusDp, border, alphaPct);

        LinearLayout lHdr = new LinearLayout(this);
        lHdr.setOrientation(LinearLayout.HORIZONTAL);
        lHdr.setGravity(Gravity.CENTER_VERTICAL);
        TextView lLab = new TextView(this);
        lLab.setText("最近打开");
        lLab.setTextColor(Color.BLACK);
        setUiTextSize(lLab, 11f);
        lLab.setTypeface(Typeface.DEFAULT_BOLD);
        lHdr.addView(lLab, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        TextView lTag = new TextView(this);
        lTag.setText("继续");
        lTag.setTextColor(Color.WHITE);
        lTag.setBackgroundColor(Color.BLACK);
        setUiTextSize(lTag, 9.5f);
        lTag.setTypeface(Typeface.DEFAULT_BOLD);
        lTag.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 1), FlatUi.dp(this, 4), FlatUi.dp(this, 1));
        lHdr.addView(lTag);
        left.addView(lHdr);

        Bitmap thumbBmp = (weReadCoverBmps[0] != null) ? weReadCoverBmps[0] : loadedPreviewBmp;
        SingleBookThumbView thumb = new SingleBookThumbView(this, thumbBmp);
        LinearLayout.LayoutParams thLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1.0f);
        thLp.topMargin = FlatUi.dp(this, 6);
        thLp.bottomMargin = FlatUi.dp(this, 6);
        left.addView(thumb, thLp);

        TextView lApp = new TextView(this);
        lApp.setText((lastReadPkg != null && !lastReadPkg.isEmpty()) ? KfbBridge.getAppLabel(this, lastReadPkg) : "无");
        lApp.setTextColor(Color.BLACK);
        setUiTextSize(lApp, 11.5f);
        lApp.setTypeface(Typeface.DEFAULT_BOLD);
        lApp.setGravity(Gravity.CENTER);
        lApp.setSingleLine(true);
        left.addView(lApp);

        left.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (lastReadPkg != null && !lastReadPkg.isEmpty()) openApp(lastReadPkg);
            }
        });
        row.addView(left, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 4.0f));

        // Right: Borderless All Apps Card (8/12)
        LinearLayout right = new LinearLayout(this);
        right.setOrientation(LinearLayout.VERTICAL);
        right.setPadding(FlatUi.dp(this, 10), FlatUi.dp(this, 8), FlatUi.dp(this, 10), FlatUi.dp(this, 8));
        applyCardBg(right, solid, radiusDp, border, alphaPct);

        LinearLayout rHdr = new LinearLayout(this);
        rHdr.setOrientation(LinearLayout.HORIZONTAL);
        rHdr.setGravity(Gravity.CENTER_VERTICAL);
        TextView rLab = new TextView(this);
        rLab.setText("全部应用");
        rLab.setTextColor(Color.BLACK);
        setUiTextSize(rLab, 11f);
        rLab.setTypeface(Typeface.DEFAULT_BOLD);
        rHdr.addView(rLab, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        TextView rCnt = new TextView(this);
        rCnt.setText(apps.size() + " 项");
        rCnt.setTextColor(Color.rgb(80, 80, 80));
        setUiTextSize(rCnt, 10.5f);
        rHdr.addView(rCnt);
        right.addView(rHdr);

        LinearLayout gridBox = new LinearLayout(this);
        gridBox.setOrientation(LinearLayout.VERTICAL);
        gridBox.setPadding(0, FlatUi.dp(this, 6), 0, 0);
        populateAppGridRows(gridBox, apps, 3, installing, busyPkgs, false);
        right.addView(gridBox, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1.0f));

        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 8.0f);
        rlp.leftMargin = FlatUi.dp(this, 10);
        row.addView(right, rlp);
        return row;
    }

    // --- CARD 2 (Default ON): Reading Time Statistics ---
    private View buildStatsCard(boolean solid, int radiusDp, boolean border, int alphaPct,
                                long todayS, long weekS, long totalS) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(FlatUi.dp(this, 6), FlatUi.dp(this, 10), FlatUi.dp(this, 6), FlatUi.dp(this, 10));
        applyCardBg(card, solid, radiusDp, border, alphaPct);

        card.addView(makeStatCol("今日阅读", KfbBridge.formatReadDuration(todayS)),
                new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        card.addView(makeVerticalDivider(FlatUi.dp(this, 26)));
        card.addView(makeStatCol("本周阅读", KfbBridge.formatReadDuration(weekS)),
                new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        card.addView(makeVerticalDivider(FlatUi.dp(this, 26)));
        card.addView(makeStatCol("总阅读时间", KfbBridge.formatReadDuration(totalS)),
                new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        return card;
    }

    private View makeStatCol(String label, String val) {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setGravity(Gravity.CENTER);

        TextView tvL = new TextView(this);
        tvL.setText(label);
        tvL.setTextColor(Color.rgb(82, 82, 82));
        setUiTextSize(tvL, 11f);
        tvL.setGravity(Gravity.CENTER);
        col.addView(tvL);

        TextView tvV = new TextView(this);
        // Make numeric duration prominent (22dp bold) and unit compact (0.56x) for clear visual hierarchy
        int spIdx = val != null ? val.indexOf(' ') : -1;
        if (spIdx > 0 && spIdx < val.length() - 1) {
            SpannableString ss = new SpannableString(val);
            ss.setSpan(new RelativeSizeSpan(0.56f), spIdx, val.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            tvV.setText(ss);
        } else {
            tvV.setText(val);
        }
        tvV.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(tvV, 22f);
        tvV.setTypeface(Typeface.DEFAULT_BOLD);
        tvV.getPaint().setFakeBoldText(true);
        tvV.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        vlp.topMargin = FlatUi.dp(this, 3);
        col.addView(tvV, vlp);
        return col;
    }

    private View makeVerticalDivider(int heightPx) {
        View v = new View(this);
        v.setBackgroundColor(Color.rgb(120, 120, 120));
        v.setLayoutParams(new LinearLayout.LayoutParams(Math.max(1, FlatUi.dp(this, 1) / 2), heightPx));
        return v;
    }

    // --- CARD 3 (Default ON): Centered Clock + Symmetrically Centered Divider + Centered Monthly Calendar ---
    private View buildClockCalendarCard(boolean solid, int radiusDp, boolean border, int alphaPct) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(FlatUi.dp(this, 12), FlatUi.dp(this, 8), FlatUi.dp(this, 12), FlatUi.dp(this, 8));
        applyCardBg(card, solid, radiusDp, border, alphaPct);

        // Left: Horizontally & Vertically Centered Clock
        LinearLayout left = new LinearLayout(this);
        left.setOrientation(LinearLayout.VERTICAL);
        left.setGravity(Gravity.CENTER);

        liveClockDigits = new TextView(this);
        liveClockDigits.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(liveClockDigits, 38f);
        liveClockDigits.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        liveClockDigits.getPaint().setFakeBoldText(true);
        liveClockDigits.setIncludeFontPadding(false);
        liveClockDigits.setGravity(Gravity.CENTER);
        left.addView(liveClockDigits);

        liveClockDate = new TextView(this);
        liveClockDate.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(liveClockDate, 13f);
        liveClockDate.setTypeface(Typeface.DEFAULT_BOLD);
        liveClockDate.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        dlp.topMargin = FlatUi.dp(this, 6);
        left.addView(liveClockDate, dlp);

        liveClockYearMonth = new TextView(this);
        liveClockYearMonth.setTextColor(Color.rgb(75, 75, 75));
        setUiTextSize(liveClockYearMonth, 11f);
        liveClockYearMonth.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams ylp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        ylp.topMargin = FlatUi.dp(this, 3);
        left.addView(liveClockYearMonth, ylp);

        card.addView(left, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 4.1f));

        // Strictly Vertically Centered Fine Divider Line (ultra-thin 1px hairline, symmetrical top/bottom margin)
        View vDiv = new View(this);
        vDiv.setBackgroundColor(Color.rgb(68, 68, 68));
        LinearLayout.LayoutParams divLp = new LinearLayout.LayoutParams(
                Math.max(1, FlatUi.dp(this, 1) / 2),
                LinearLayout.LayoutParams.MATCH_PARENT);
        int vm = FlatUi.dp(this, 8);
        int hm = FlatUi.dp(this, 10);
        divLp.setMargins(hm, vm, hm, vm);
        card.addView(vDiv, divLp);

        // Right: Strictly Vertically Centered Monthly Calendar Canvas
        liveCalView = new CalendarGridView(this);
        card.addView(liveCalView, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 5.9f));

        return card;
    }

    // --- CARD 3b (Optional): Standalone Centered Large Clock (No Calendar) ---
    private View buildStandaloneClockCard(boolean solid, int radiusDp, boolean border, int alphaPct) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setGravity(Gravity.CENTER);
        card.setPadding(FlatUi.dp(this, 16), FlatUi.dp(this, 14), FlatUi.dp(this, 16), FlatUi.dp(this, 14));
        applyCardBg(card, solid, radiusDp, border, alphaPct);

        liveSoloDigits = new TextView(this);
        liveSoloDigits.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(liveSoloDigits, 50f);
        liveSoloDigits.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        liveSoloDigits.getPaint().setFakeBoldText(true);
        liveSoloDigits.setIncludeFontPadding(false);
        liveSoloDigits.setGravity(Gravity.CENTER);
        card.addView(liveSoloDigits);

        View bar = new View(this);
        bar.setBackgroundColor(Color.rgb(17, 17, 17));
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(FlatUi.dp(this, 44), Math.max(2, FlatUi.dp(this, 2)));
        blp.topMargin = FlatUi.dp(this, 8);
        blp.bottomMargin = FlatUi.dp(this, 8);
        card.addView(bar, blp);

        liveSoloDate = new TextView(this);
        liveSoloDate.setTextColor(Color.rgb(34, 34, 34));
        setUiTextSize(liveSoloDate, 13.5f);
        liveSoloDate.setTypeface(Typeface.DEFAULT_BOLD);
        liveSoloDate.setGravity(Gravity.CENTER);
        card.addView(liveSoloDate);

        return card;
    }

    // --- CARD 4 (Default ON): Centered Bold System-Font Motto / Random Poetry ---
    private View buildMottoCard(boolean solid, int radiusDp, boolean border, int alphaPct) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setGravity(Gravity.CENTER);
        card.setPadding(FlatUi.dp(this, 16), FlatUi.dp(this, 12), FlatUi.dp(this, 16), FlatUi.dp(this, 12));
        applyCardBg(card, solid, radiusDp, border, alphaPct);

        liveMottoText = new TextView(this);
        liveMottoText.setTextColor(Color.rgb(17, 17, 17));
        setUiTextSize(liveMottoText, 17f);
        liveMottoText.setTypeface(Typeface.DEFAULT_BOLD);
        liveMottoText.getPaint().setFakeBoldText(true);
        liveMottoText.setGravity(Gravity.CENTER);
        card.addView(liveMottoText);

        liveMottoAuthor = new TextView(this);
        liveMottoAuthor.setTextColor(Color.rgb(85, 85, 85));
        setUiTextSize(liveMottoAuthor, 10.5f);
        liveMottoAuthor.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        alp.topMargin = FlatUi.dp(this, 5);
        card.addView(liveMottoAuthor, alp);

        card.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (customMotto == null || customMotto.isEmpty()) {
                    int n = PoemLibrary.POEMS.length;
                    int next = (int) (Math.abs(System.nanoTime()) % Math.max(1, n - 1));
                    if (next >= poemIdx) next++;
                    poemIdx = next % n;
                    updateClockAndMottoText();
                }
            }
        });
        return card;
    }

    private void updateClockAndMottoText() {
        Calendar cal = Calendar.getInstance();
        String hm = new SimpleDateFormat("HH:mm", Locale.US).format(cal.getTime());
        int y = cal.get(Calendar.YEAR);
        int m = cal.get(Calendar.MONTH);
        int d = cal.get(Calendar.DAY_OF_MONTH);
        int dow = cal.get(Calendar.DAY_OF_WEEK);
        String wk = (dow >= 1 && dow <= 7) ? CN_WEEK[dow] : "";
        String monCn = (m >= 0 && m < 12) ? CN_MONTH[m] : "";

        if (liveClockDigits != null) liveClockDigits.setText(hm);
        if (liveClockDate != null) liveClockDate.setText((m + 1) + "月" + d + "日 " + wk);
        if (liveClockYearMonth != null) liveClockYearMonth.setText(y + " 年 · " + monCn);
        if (liveCalView != null) liveCalView.setDate(y, m, d);

        if (liveSoloDigits != null) liveSoloDigits.setText(hm);
        if (liveSoloDate != null) liveSoloDate.setText(y + "年" + (m + 1) + "月" + d + "日 · " + wk);

        if (liveMottoText != null) {
            if (customMotto != null && !customMotto.isEmpty()) {
                liveMottoText.setText(customMotto);
                if (liveMottoAuthor != null) liveMottoAuthor.setVisibility(View.GONE);
            } else {
                String[] p = PoemLibrary.POEMS[Math.abs(poemIdx) % PoemLibrary.POEMS.length];
                liveMottoText.setText(p[0]);
                if (liveMottoAuthor != null) {
                    liveMottoAuthor.setText("— " + p[1]);
                    liveMottoAuthor.setVisibility(View.VISIBLE);
                }
            }
        }
    }

    private void populateAppGridRows(LinearLayout container, List<String> apps, int cols,
                                     boolean installing, Set<String> busyPkgs, final boolean closeOverlayOnTap) {
        if (apps.isEmpty()) {
            TextView empty = new TextView(this);
            empty.setText(lastBusyState
                    ? "正在安装并加速 APK，请稍候..."
                    : "尚未检测到应用，请将 .apk 放入 kinadriod/apks/ 后重启");
            empty.setTextColor(Color.BLACK);
            empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
            empty.setPadding(FlatUi.dp(this, 6), FlatUi.dp(this, 12), FlatUi.dp(this, 6), FlatUi.dp(this, 12));
            container.addView(empty);
            return;
        }
        int idx = 0;
        while (idx < apps.size()) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.TOP);
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            if (idx > 0) rlp.topMargin = FlatUi.dp(this, closeOverlayOnTap ? 16 : 8);

            for (int c = 0; c < cols; c++) {
                LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                        0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
                if (idx < apps.size()) {
                    final String pkg = apps.get(idx);
                    row.addView(makeBorderlessAppTile(pkg, isPkgBlocked(pkg, installing, busyPkgs),
                            closeOverlayOnTap ? 46 : 36, closeOverlayOnTap), clp);
                    idx++;
                } else {
                    row.addView(new View(this), clp);
                }
            }
            container.addView(row, rlp);
        }
    }

    private View makeBorderlessAppTile(final String pkg, final boolean blocked, int iconDp, final boolean closeOverlay) {
        final LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER_HORIZONTAL);
        item.setBackgroundColor(Color.TRANSPARENT);
        item.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 4), FlatUi.dp(this, 4), FlatUi.dp(this, 4));

        final FlatUi.FlatIconView icon = new FlatUi.FlatIconView(this, KfbBridge.iconKindFor(pkg));
        int sz = FlatUi.dp(this, iconDp);
        item.addView(icon, new LinearLayout.LayoutParams(sz, sz));

        final TextView title = new TextView(this);
        title.setText(KfbBridge.getAppLabel(this, pkg));
        title.setTextColor(Color.BLACK);
        setUiTextSize(title, closeOverlay ? 13f : 11.5f);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.getPaint().setFakeBoldText(true);
        title.setGravity(Gravity.CENTER);
        title.setSingleLine(true);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.topMargin = FlatUi.dp(this, 4);
        item.addView(title, tlp);

        if (blocked) {
            TextView tag = new TextView(this);
            tag.setText(isInstallingNow() ? "安装中" : "加速中");
            tag.setTextColor(Color.WHITE);
            tag.setBackgroundColor(Color.BLACK);
            tag.setTextSize(TypedValue.COMPLEX_UNIT_SP, 9.5f);
            tag.setTypeface(Typeface.DEFAULT_BOLD);
            tag.setPadding(FlatUi.dp(this, 4), FlatUi.dp(this, 1), FlatUi.dp(this, 4), FlatUi.dp(this, 1));
            LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            glp.topMargin = FlatUi.dp(this, 2);
            item.addView(tag, glp);
        }

        item.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (closeOverlay && allAppsOverlay != null) {
                    allAppsOverlay.setVisibility(View.GONE);
                }
                openApp(pkg);
            }
        });
        return item;
    }

    // --- Custom Canvas: 5-Book Layered CoverFlow Bookstack (1dp crisp thin borders) ---
    private static final class CoverFlowBookView extends View {
        private final Bitmap centerBmp;
        private final Bitmap[] sideBmps;
        private final Paint pFill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pBorder = new Paint();
        private final Paint pBmp = new Paint(Paint.FILTER_BITMAP_FLAG);
        private final Paint pText = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float dp1;

        CoverFlowBookView(Context ctx, Bitmap center, Bitmap[] sides) {
            super(ctx);
            this.centerBmp = center;
            this.sideBmps = sides;
            this.dp1 = Math.max(1f, FlatUi.dp(ctx, 1));
            pFill.setStyle(Paint.Style.FILL);
            pBorder.setStyle(Paint.Style.STROKE);
            pBorder.setAntiAlias(false);
            pBorder.setStrokeWidth(1.0f);
            pText.setColor(Color.rgb(34, 34, 34));
            pText.setTextSize(TypedValue.applyDimension(
                    TypedValue.COMPLEX_UNIT_SP, 9, ctx.getResources().getDisplayMetrics()));
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            int w = MeasureSpec.getSize(widthMeasureSpec);
            float bookW = w * 0.28f;
            float bookH = bookW / 0.75f;
            int desiredH = Math.round(bookH + dp1 * 4f);
            setMeasuredDimension(w, resolveSize(desiredH, heightMeasureSpec));
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 10 || h <= 10) return;

            float padV = dp1 * 2f;
            float bookH = h - padV * 2f;
            float bookW = bookH * 0.75f;
            float maxBookW = w * 0.28f;
            if (bookW > maxBookW) {
                bookW = maxBookW;
                bookH = bookW / 0.75f;
            }
            float cx = w / 2f;
            float cy = h / 2f;

            // Layer 3 (Far-Left & Far-Right, 74% height, tucked overlap +-106%)
            drawBookSlot(c, cx - bookW * 1.06f, cy, bookW * 0.74f, bookH * 0.74f,
                    sideBmps != null ? sideBmps[0] : null, 0, Color.rgb(60, 60, 60));
            drawBookSlot(c, cx + bookW * 1.06f, cy, bookW * 0.74f, bookH * 0.74f,
                    sideBmps != null ? sideBmps[1] : null, 1, Color.rgb(60, 60, 60));

            // Layer 2 (Mid-Left & Mid-Right, 86% height, tucked overlap +-58%)
            drawBookSlot(c, cx - bookW * 0.58f, cy, bookW * 0.86f, bookH * 0.86f,
                    sideBmps != null ? sideBmps[2] : null, 2, Color.rgb(34, 34, 34));
            drawBookSlot(c, cx + bookW * 0.58f, cy, bookW * 0.86f, bookH * 0.86f,
                    sideBmps != null ? sideBmps[3] : null, 3, Color.rgb(34, 34, 34));

            // Layer 1 (Center Active Book, 100% height, crisp 1dp black border)
            drawBookSlot(c, cx, cy, bookW, bookH, centerBmp, -1, Color.rgb(17, 17, 17));
        }

        private void drawBookSlot(Canvas c, float cx, float cy, float bw, float bh,
                                  Bitmap bmp, int sketchKind, int borderColor) {
            float l = Math.round(cx - bw / 2f);
            float t = Math.round(cy - bh / 2f);
            float r = Math.round(cx + bw / 2f);
            float b = Math.round(cy + bh / 2f);
            RectF dst = new RectF(l, t, r, b);
            pFill.setColor(Color.rgb(250, 250, 247));
            c.drawRect(dst, pFill);

            if (bmp != null && !bmp.isRecycled()) {
                drawCenterCrop(c, bmp, dst, pBmp);
            } else if (sketchKind < 0) {
                drawPlaceholderPage(c, dst, dp1, pFill, pText);
            } else {
                drawInkBookSketch(c, dst, sketchKind, pFill);
            }

            pBorder.setColor(borderColor);
            c.drawRect(l + 0.5f, t + 0.5f, r - 0.5f, b - 0.5f, pBorder);
        }
    }

    private static final class SingleBookThumbView extends View {
        private final Bitmap bmp;
        private final Paint pFill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pBorder = new Paint();
        private final Paint pBmp = new Paint(Paint.FILTER_BITMAP_FLAG);
        private final Paint pText = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float dp1;

        SingleBookThumbView(Context ctx, Bitmap bmp) {
            super(ctx);
            this.bmp = bmp;
            this.dp1 = Math.max(1f, FlatUi.dp(ctx, 1));
            pFill.setStyle(Paint.Style.FILL);
            pBorder.setStyle(Paint.Style.STROKE);
            pBorder.setAntiAlias(false);
            pBorder.setStrokeWidth(1.0f);
            pBorder.setColor(Color.rgb(17, 17, 17));
            pText.setColor(Color.rgb(34, 34, 34));
            pText.setTextSize(TypedValue.applyDimension(
                    TypedValue.COMPLEX_UNIT_SP, 8, ctx.getResources().getDisplayMetrics()));
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 6 || h <= 6) return;
            float bw = Math.min(w - dp1 * 2f, (h - dp1 * 2f) * 0.75f);
            float bh = bw / 0.75f;
            RectF dst = new RectF((w - bw) / 2f, (h - bh) / 2f, (w + bw) / 2f, (h + bh) / 2f);
            pFill.setColor(Color.rgb(250, 250, 247));
            c.drawRect(dst, pFill);
            if (bmp != null && !bmp.isRecycled()) {
                drawCenterCrop(c, bmp, dst, pBmp);
            } else {
                drawPlaceholderPage(c, dst, dp1, pFill, pText);
            }
            c.drawRect(dst, pBorder);
        }
    }

    private static void drawCenterCrop(Canvas c, Bitmap bmp, RectF dst, Paint p) {
        int bw = bmp.getWidth();
        int bh = bmp.getHeight();
        if (bw <= 0 || bh <= 0) return;
        float dstAspect = dst.width() / dst.height();
        float srcAspect = (float) bw / (float) bh;
        Rect src;
        if (srcAspect > dstAspect) {
            int cropW = Math.round(bh * dstAspect);
            int x0 = (bw - cropW) / 2;
            src = new Rect(x0, 0, x0 + cropW, bh);
        } else {
            int cropH = Math.round(bw / dstAspect);
            int y0 = (bh - cropH) / 2;
            src = new Rect(0, y0, bw, y0 + cropH);
        }
        c.drawBitmap(bmp, src, dst, p);
    }

    private static void drawPlaceholderPage(Canvas c, RectF r, float dp1, Paint pFill, Paint pText) {
        float px = r.width() * 0.12f;
        float y = r.top + r.height() * 0.14f;
        pFill.setColor(Color.rgb(180, 180, 180));
        c.drawRect(r.left + px, y, r.right - px, y + dp1, pFill);
        pFill.setColor(Color.rgb(70, 70, 70));
        float lineH = r.height() * 0.085f;
        for (int i = 0; i < 6; i++) {
            float ly = y + r.height() * 0.11f + i * lineH;
            float rx = (i == 2 || i == 5) ? (r.left + r.width() * 0.62f) : (r.right - px);
            c.drawRect(r.left + px, ly, rx, ly + dp1 * 1.4f, pFill);
        }
        c.drawText("继续阅读", r.left + px, r.top + r.height() * 0.11f, pText);
    }

    private static void drawInkBookSketch(Canvas c, RectF r, int kind, Paint pFill) {
        c.save();
        c.clipRect(r);
        if (kind == 0) {
            pFill.setColor(Color.rgb(220, 219, 213));
            c.drawRect(r, pFill);
            Path m1 = new Path();
            m1.moveTo(r.left, r.bottom);
            m1.lineTo(r.left, r.top + r.height() * 0.62f);
            m1.quadTo(r.left + r.width() * 0.45f, r.top + r.height() * 0.44f, r.right, r.top + r.height() * 0.56f);
            m1.lineTo(r.right, r.bottom);
            m1.close();
            pFill.setColor(Color.rgb(142, 145, 141));
            c.drawPath(m1, pFill);
            Path m2 = new Path();
            m2.moveTo(r.left, r.bottom);
            m2.lineTo(r.left, r.top + r.height() * 0.78f);
            m2.quadTo(r.left + r.width() * 0.55f, r.top + r.height() * 0.68f, r.right, r.top + r.height() * 0.76f);
            m2.lineTo(r.right, r.bottom);
            m2.close();
            pFill.setColor(Color.rgb(92, 95, 92));
            c.drawPath(m2, pFill);
        } else if (kind == 1) {
            pFill.setColor(Color.rgb(242, 241, 236));
            c.drawRect(r, pFill);
            pFill.setColor(Color.rgb(198, 196, 188));
            c.drawCircle(r.left + r.width() * 0.64f, r.top + r.height() * 0.30f, r.width() * 0.22f, pFill);
        } else if (kind == 2) {
            pFill.setColor(Color.rgb(246, 245, 240));
            c.drawRect(r, pFill);
            pFill.setColor(Color.rgb(110, 110, 110));
            c.drawRect(r.left + r.width() * 0.18f, r.top + r.height() * 0.14f,
                    r.left + r.width() * 0.22f, r.bottom, pFill);
            c.drawRect(r.left + r.width() * 0.22f, r.top + r.height() * 0.36f,
                    r.left + r.width() * 0.54f, r.top + r.height() * 0.40f, pFill);
            c.drawRect(r.left + r.width() * 0.22f, r.top + r.height() * 0.58f,
                    r.left + r.width() * 0.48f, r.top + r.height() * 0.62f, pFill);
        } else {
            pFill.setColor(Color.rgb(232, 231, 225));
            c.drawRect(r, pFill);
            pFill.setColor(Color.rgb(160, 162, 157));
            c.drawRect(r.left, r.top + r.height() * 0.64f, r.right, r.bottom, pFill);
            pFill.setColor(Color.rgb(112, 116, 112));
            c.drawRect(r.left, r.top + r.height() * 0.80f, r.right, r.bottom, pFill);
        }
        c.restore();
    }

    // --- Custom Canvas: Strictly Vertically Centered Monthly Calendar Grid ---
    private static final class CalendarGridView extends View {
        private static final String[] HEADS = new String[] { "一", "二", "三", "四", "五", "六", "日" };
        private int year = 2026;
        private int month = 0; // 0-based
        private int today = 1;

        private final Paint pHead = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pDay = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pTodayBg = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pTodayTxt = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pLine = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float dp1;

        CalendarGridView(Context ctx) {
            super(ctx);
            dp1 = Math.max(1f, FlatUi.dp(ctx, 1));
            DisplayMetrics dm = ctx.getResources().getDisplayMetrics();

            pHead.setColor(Color.rgb(75, 75, 75));
            pHead.setTextSize(uiPx(ctx, 10f));
            pHead.setTypeface(Typeface.DEFAULT_BOLD);
            pHead.setTextAlign(Paint.Align.CENTER);

            pDay.setColor(Color.rgb(17, 17, 17));
            pDay.setTextSize(uiPx(ctx, 11.5f));
            pDay.setTypeface(Typeface.MONOSPACE);
            pDay.setTextAlign(Paint.Align.CENTER);

            pTodayBg.setColor(Color.rgb(17, 17, 17));
            pTodayBg.setStyle(Paint.Style.FILL);

            pTodayTxt.setColor(Color.WHITE);
            pTodayTxt.setTextSize(uiPx(ctx, 11.5f));
            pTodayTxt.setTypeface(Typeface.create(Typeface.MONOSPACE, Typeface.BOLD));
            pTodayTxt.setTextAlign(Paint.Align.CENTER);

            pLine.setColor(Color.rgb(195, 195, 195));
            pLine.setStrokeWidth(dp1);
        }

        void setDate(int y, int m, int d) {
            if (year != y || month != m || today != d) {
                year = y;
                month = m;
                today = d;
                invalidate();
            }
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 20 || h <= 20) return;

            Calendar cal = Calendar.getInstance();
            cal.set(year, month, 1);
            int firstDow = (cal.get(Calendar.DAY_OF_WEEK) + 5) % 7; // Monday=0 .. Sunday=6
            int daysInMonth = cal.getActualMaximum(Calendar.DAY_OF_MONTH);
            int numRows = (firstDow + daysInMonth + 6) / 7;

            float sc = uiScale(getContext());
            float colW = w / 7f;
            float headH = Math.min(dp1 * 18f * sc, h / (numRows + 1.5f));
            float gapLine = dp1 * 4f * sc;
            float maxRowH = (h - headH - gapLine) / numRows;
            float rowH = Math.min(dp1 * 21f * sc, maxRowH);
            float totalH = headH + gapLine + rowH * numRows;
            float startY = (h - totalH) / 2f;

            // Header row (Mon..Sun)
            Paint.FontMetrics hfm = pHead.getFontMetrics();
            float headBaseY = startY + headH / 2f - (hfm.ascent + hfm.descent) / 2f;
            for (int col = 0; col < 7; col++) {
                c.drawText(HEADS[col], colW * (col + 0.5f), headBaseY, pHead);
            }
            float lineY = startY + headH + gapLine * 0.4f;
            c.drawLine(0, lineY, w, lineY, pLine);

            // Date rows (strictly vertically centered)
            Paint.FontMetrics dfm = pDay.getFontMetrics();
            float gridTop = startY + headH + gapLine;
            for (int day = 1; day <= daysInMonth; day++) {
                int cell = firstDow + day - 1;
                int row = cell / 7;
                int col = cell % 7;
                float cx = colW * (col + 0.5f);
                float cy = gridTop + rowH * (row + 0.5f);
                float baseY = cy - (dfm.ascent + dfm.descent) / 2f;
                if (day == today) {
                    float boxW = Math.min(colW * 0.78f, rowH * 1.15f);
                    float boxH = rowH * 0.84f;
                    c.drawRect(cx - boxW / 2f, cy - boxH / 2f, cx + boxW / 2f, cy + boxH / 2f, pTodayBg);
                    c.drawText(String.valueOf(day), cx, baseY, pTodayTxt);
                } else {
                    c.drawText(String.valueOf(day), cx, baseY, pDay);
                }
            }
        }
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

    private void openApp(String pkg) {
        boolean installing = isInstallingNow();
        Set<String> busyPkgs = readAotBusyPkgs();
        if (isPkgBlocked(pkg, installing, busyPkgs)) {
            String label = KfbBridge.getAppLabel(this, pkg);
            String msg = installing
                    ? "正在安装新应用，完成后将自动进行原生加速，请稍候片刻再打开。"
                    : "「" + label + "」正在进行原生加速优化，完成后会自动解锁，请稍候片刻再打开。";
            FlatUi.showFlatConfirmDialog(this, "请稍候", msg, "知道了", null, null);
            refreshAll(false);
            return;
        }
        KfbBridge.writeFg(pkg);
        CornerHud.setOnDesktop(this, false);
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
        KfbBridge.sendCmd("launch " + pkg);
    }

    private void startOnlineUpdateFlow() {
        Map<String, String> st = KfbBridge.readStatus(this);
        if (!"1".equals(st.get("wifi"))) {
            FlatUi.showFlatConfirmDialog(this, "检查在线更新",
                    "当前 Wi-Fi 已关闭，请先点右上角「面板」开启 Wi-Fi 后再检查更新。",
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

        final String[] curNonce = new String[] { String.valueOf(System.currentTimeMillis()) };
        final int[] pollCount = new int[] { 0 };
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

    private void registerTickReceiver() {
        if (mTickReceiver != null) return;
        mTickReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (isFinishing()) return;
                updateClockAndMottoText();
                if (intent != null && Intent.ACTION_BATTERY_CHANGED.equals(intent.getAction())) {
                    int lv = intent.getIntExtra("level", -1);
                    int sc = intent.getIntExtra("scale", 100);
                    if (lv >= 0 && sc > 0 && txtBattery != null) {
                        txtBattery.setText(Math.min(100, lv * 100 / sc) + "%");
                    }
                }
            }
        };
        IntentFilter f = new IntentFilter();
        f.addAction(Intent.ACTION_TIME_TICK);
        f.addAction(Intent.ACTION_TIME_CHANGED);
        f.addAction(Intent.ACTION_BATTERY_CHANGED);
        try {
            registerReceiver(mTickReceiver, f);
        } catch (Throwable ignored) {
            mTickReceiver = null;
        }
    }

    private void unregisterTickReceiver() {
        if (mTickReceiver != null) {
            try { unregisterReceiver(mTickReceiver); } catch (Throwable ignored) {}
            mTickReceiver = null;
        }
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
                if (!isFinishing()) refreshAll(true);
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
