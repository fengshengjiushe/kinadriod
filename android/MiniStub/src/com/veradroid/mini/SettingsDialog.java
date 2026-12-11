package com.veradroid.mini;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.text.InputFilter;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Flat Monochrome E-Ink Settings Suite (0% idle RAM/CPU — instantiated strictly on tap).
 * 1. Uninstall installed user app
 * 2. Uninstall kinadriod completely
 * 3. Clear cache (single app or all kinadriod caches, preserving logins & books)
 * 4. Resize Android storage image (-500M / +500M with gray preview delta bar)
 * 5. Customize home desktop title (default "kinadriod")
 */
final class SettingsDialog {
    private static final int STEP_MB = 500;
    private static final int MIN_IMG_MB = 700;
    private static final int SHRINK_SAFETY_MB = 180;
    private static final int GROW_SAFETY_MB = 220;
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SettingsDialog() {}

    static void showMainMenu(final Context ctx, final Runnable onDone) {
        if (ctx == null) return;
        KfbBridge.sendCmd("status");
        final String[] items = new String[] {
            "1. 卸载应用",
            "2. 卸载 kinadriod",
            "3. 清除缓存",
            "4. 安卓空间大小调整",
            "5. 自定义首页名称",
            "6. 桌面美化设置"
        };
        FlatUi.showFlatListDialog(ctx, "设置", items, -1, new FlatUi.OnItemPickListener() {
            @Override
            public void onPick(int which) {
                switch (which) {
                    case 0:
                        showUninstallAppDialog(ctx, onDone);
                        break;
                    case 1:
                        showUninstallKinadriodDialog(ctx);
                        break;
                    case 2:
                        showClearCacheDialog(ctx, onDone);
                        break;
                    case 3:
                        showStorageResizeDialog(ctx);
                        break;
                    case 4:
                        showCustomTitleDialog(ctx, onDone);
                        break;
                    case 5:
                        showDesktopBeautifyDialog(ctx, onDone);
                        break;
                }
            }
        });
    }

    // --- 1. Uninstall User App ---
    private static void showUninstallAppDialog(final Context ctx, final Runnable onDone) {
        List<String> userApps = KfbBridge.getInstalledUserApps(ctx);
        if (userApps == null || userApps.isEmpty()) {
            FlatUi.showFlatConfirmDialog(ctx, "卸载应用", "当前尚未安装任何第三方安卓应用。", "知道了", null, null);
            return;
        }
        final String[] pkgs = userApps.toArray(new String[userApps.size()]);
        final String[] labels = new String[pkgs.length];
        for (int i = 0; i < pkgs.length; i++) {
            labels[i] = KfbBridge.getAppLabel(ctx, pkgs[i]) + " (" + pkgs[i] + ")";
        }
        FlatUi.showFlatListDialog(ctx, "选择要卸载的应用", labels, -1, new FlatUi.OnItemPickListener() {
            @Override
            public void onPick(final int which) {
                final String pkg = pkgs[which];
                final String name = KfbBridge.getAppLabel(ctx, pkg);
                FlatUi.showFlatConfirmDialog(
                        ctx,
                        "确认卸载应用",
                        "确定要卸载「" + name + "」吗？\n\n卸载后该应用的本地数据也会一并移除。",
                        "确认卸载",
                        new Runnable() {
                            @Override public void run() {
                                KfbBridge.sendCmd("uninstallapp " + pkg);
                                if (onDone != null) onDone.run();
                            }
                        },
                        "取消"
                );
            }
        });
    }

    // --- 2. Uninstall kinadriod ---
    private static void showUninstallKinadriodDialog(final Context ctx) {
        FlatUi.showFlatConfirmDialog(
                ctx,
                "卸载 kinadriod",
                "确定要彻底卸载 kinadriod 吗？\n\n将会停止安卓容器，删除系统镜像、所有已装安卓应用及书架入口，并返回 Kindle 原生系统（不影响你的 Kindle 原生书籍和越狱）。",
                "确认卸载",
                new Runnable() {
                    @Override public void run() {
                        KfbBridge.sendCmd("uninstallkinadriod");
                    }
                },
                "取消"
        );
    }

    // --- 3. Clear Cache (Secondary Panel) ---
    private static void showClearCacheDialog(final Context ctx, final Runnable onDone) {
        List<String> userApps = KfbBridge.getInstalledUserApps(ctx);
        final List<String> targets = new ArrayList<String>();
        final List<String> labels = new ArrayList<String>();

        targets.add("all");
        labels.add("清除 kinadriod 全部缓存（保留登录与书籍）");

        if (userApps != null) {
            for (int i = 0; i < userApps.size(); i++) {
                String pkg = userApps.get(i);
                targets.add(pkg);
                labels.add("清除「" + KfbBridge.getAppLabel(ctx, pkg) + "」缓存");
            }
        }

        FlatUi.showFlatListDialog(
                ctx,
                "清除缓存",
                labels.toArray(new String[labels.size()]),
                -1,
                new FlatUi.OnItemPickListener() {
                    @Override
                    public void onPick(int which) {
                        runClearCache(ctx, targets.get(which), labels.get(which), onDone);
                    }
                }
        );
    }

    private static void runClearCache(final Context ctx, final String target,
                                      final String title, final Runnable onDone) {
        final Dialog dlg = createFlatDialog(ctx, 0.84f, false);
        LinearLayout card = makeDialogCard(ctx, "清除缓存");

        final TextView tvMsg = new TextView(ctx);
        tvMsg.setText("正在执行：" + title + "\n请稍候...");
        tvMsg.setTextColor(Color.BLACK);
        tvMsg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        tvMsg.setPadding(FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 18), FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 18));
        card.addView(tvMsg);

        LinearLayout btnRow = new LinearLayout(ctx);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setPadding(FlatUi.dp(ctx, 14), 0, FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 14));
        final TextView btnOk = FlatUi.makeBtn(ctx, "清理中...", false);
        btnOk.setEnabled(false);
        btnOk.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });
        btnRow.addView(btnOk, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
        card.addView(btnRow);

        attachCardToDialog(ctx, dlg, card, 0.84f, false);

        final String nonce = String.valueOf(System.currentTimeMillis());
        final int[] tries = new int[]{0};
        final Runnable[] poller = new Runnable[1];
        poller[0] = new Runnable() {
            @Override
            public void run() {
                if (!dlg.isShowing()) return;
                tries[0]++;
                Map<String, String> op = KfbBridge.readOpState();
                if (nonce.equals(op.get("nonce"))) {
                    String st = op.get("state");
                    String msg = op.get("msg");
                    if ("done".equals(st) || "error".equals(st)) {
                        tvMsg.setText(msg != null && !msg.isEmpty() ? msg : "缓存清理完成。");
                        btnOk.setText("知道了");
                        btnOk.setEnabled(true);
                        FlatUi.styleBtn(ctx, btnOk, true);
                        if (onDone != null) onDone.run();
                        return;
                    }
                }
                if (tries[0] >= 35) {
                    tvMsg.setText("清理请求已执行，请返回查看最新剩余空间。");
                    btnOk.setText("知道了");
                    btnOk.setEnabled(true);
                    FlatUi.styleBtn(ctx, btnOk, true);
                    return;
                }
                MAIN.postDelayed(this, 350L);
            }
        };

        dlg.setOnDismissListener(new DialogInterface.OnDismissListener() {
            @Override public void onDismiss(DialogInterface d) {
                MAIN.removeCallbacks(poller[0]);
            }
        });

        dlg.show();
        KfbBridge.sendCmd("clearcache " + nonce + " " + target);
        MAIN.postDelayed(poller[0], 350L);
    }

    // --- 4. Storage Size Adjustment (-500M / +500M with Gray Preview Bar) ---
    private static void showStorageResizeDialog(final Context ctx) {
        Map<String, String> st = KfbBridge.readStatus(ctx);
        int imgMb = parseInt(st.get("imgsize_mb"), 0);
        int totalMb = parseInt(st.get("disktotal_mb"), 0);
        int usedMb = parseInt(st.get("diskused_mb"), 0);
        int freeMb = parseInt(st.get("diskfree_mb"), 0);
        int hostFreeMb = parseInt(st.get("hostfree_mb"), 0);

        if (imgMb <= 0) imgMb = totalMb > 0 ? totalMb : (usedMb + freeMb);
        if (imgMb <= 0) imgMb = 1280;
        if (usedMb <= 0 && imgMb > freeMb) usedMb = Math.max(0, imgMb - freeMb);

        final int curImgMb = imgMb;
        final int curUsedMb = Math.min(usedMb, curImgMb);
        final int curHostFreeMb = Math.max(0, hostFreeMb);
        final int minTargetMb = Math.max(MIN_IMG_MB, curUsedMb + SHRINK_SAFETY_MB);
        final int maxTargetMb = curImgMb + Math.max(0, curHostFreeMb - GROW_SAFETY_MB);
        final int[] targetMb = new int[]{curImgMb};

        final Dialog dlg = createFlatDialog(ctx, 0.88f, true);
        LinearLayout card = makeDialogCard(ctx, "安卓空间大小调整");

        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14));

        final TextView tvStat = new TextView(ctx);
        tvStat.setTextColor(Color.BLACK);
        tvStat.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        tvStat.setLineSpacing(FlatUi.dp(ctx, 3), 1.0f);
        body.addView(tvStat);

        // Bar row: [-500M]  [=== StoragePreviewBar ===]  [+500M]
        LinearLayout barRow = new LinearLayout(ctx);
        barRow.setOrientation(LinearLayout.HORIZONTAL);
        barRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams brLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        brLp.topMargin = FlatUi.dp(ctx, 14);

        final TextView btnMinus = FlatUi.makeBtn(ctx, "-500M", false);
        btnMinus.setPadding(FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10));
        barRow.addView(btnMinus);

        final StoragePreviewBar bar = new StoragePreviewBar(ctx);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(0, FlatUi.dp(ctx, 42), 1.0f);
        blp.leftMargin = FlatUi.dp(ctx, 8);
        blp.rightMargin = FlatUi.dp(ctx, 8);
        barRow.addView(bar, blp);

        final TextView btnPlus = FlatUi.makeBtn(ctx, "+500M", false);
        btnPlus.setPadding(FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10));
        barRow.addView(btnPlus);
        body.addView(barRow, brLp);

        // Legend row showing black=used, white=free, gray=pending delta
        LinearLayout legendRow = new LinearLayout(ctx);
        legendRow.setOrientation(LinearLayout.HORIZONTAL);
        legendRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams lgLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lgLp.topMargin = FlatUi.dp(ctx, 10);
        addLegendSwatch(ctx, legendRow, Color.BLACK, "已用");
        addLegendSwatch(ctx, legendRow, Color.WHITE, "可用");
        addLegendSwatch(ctx, legendRow, Color.rgb(160, 160, 160), "预变化");
        body.addView(legendRow, lgLp);

        final TextView tvPreview = new TextView(ctx);
        tvPreview.setTextColor(Color.BLACK);
        tvPreview.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        tvPreview.setTypeface(Typeface.DEFAULT_BOLD);
        tvPreview.getPaint().setFakeBoldText(true);
        LinearLayout.LayoutParams pvLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        pvLp.topMargin = FlatUi.dp(ctx, 10);
        body.addView(tvPreview, pvLp);

        // Confirm / Cancel row
        LinearLayout btnRow = new LinearLayout(ctx);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams actLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        actLp.topMargin = FlatUi.dp(ctx, 16);

        TextView btnCancel = FlatUi.makeBtn(ctx, "取消", false);
        btnCancel.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        clp.rightMargin = FlatUi.dp(ctx, 8);
        btnRow.addView(btnCancel, clp);

        final TextView btnConfirm = FlatUi.makeBtn(ctx, "确认", true);
        btnRow.addView(btnConfirm, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        body.addView(btnRow, actLp);

        card.addView(body);
        attachCardToDialog(ctx, dlg, card, 0.88f, true);

        final Runnable updatePreview = new Runnable() {
            @Override
            public void run() {
                int delta = targetMb[0] - curImgMb;
                boolean canMinus = (targetMb[0] - STEP_MB) >= minTargetMb;
                boolean canPlus = (targetMb[0] + STEP_MB) <= maxTargetMb;

                tvStat.setText("当前已用 " + curUsedMb + " MB  /  当前安卓总空间 " + curImgMb
                        + " MB\nKindle 剩余可用空间：" + curHostFreeMb + " MB");
                bar.setValues(curUsedMb, curImgMb, targetMb[0]);

                if (delta > 0) {
                    tvPreview.setText("预调整：" + curImgMb + " MB → " + targetMb[0] + " MB（增加 +" + delta + " MB）");
                } else if (delta < 0) {
                    tvPreview.setText("预调整：" + curImgMb + " MB → " + targetMb[0] + " MB（缩减 " + delta + " MB）");
                } else {
                    tvPreview.setText("当前未变更（点左右按钮每次增减 500 MB）");
                }

                btnMinus.setEnabled(canMinus);
                btnMinus.setAlpha(canMinus ? 1.0f : 0.35f);
                btnPlus.setEnabled(canPlus);
                btnPlus.setAlpha(canPlus ? 1.0f : 0.35f);
                btnConfirm.setEnabled(delta != 0);
                btnConfirm.setAlpha(delta != 0 ? 1.0f : 0.4f);
            }
        };

        btnMinus.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (targetMb[0] - STEP_MB >= minTargetMb) {
                    targetMb[0] -= STEP_MB;
                    updatePreview.run();
                }
            }
        });
        btnPlus.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (targetMb[0] + STEP_MB <= maxTargetMb) {
                    targetMb[0] += STEP_MB;
                    updatePreview.run();
                }
            }
        });
        btnConfirm.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                final int finalMb = targetMb[0];
                int delta = finalMb - curImgMb;
                if (delta == 0) return;
                dlg.dismiss();
                String action = delta > 0 ? ("扩容 +" + delta + " MB") : ("缩容 " + delta + " MB");
                FlatUi.showFlatConfirmDialog(
                        ctx,
                        "确认调整安卓空间",
                        "即将把安卓空间从 " + curImgMb + " MB 调整为 " + finalMb + " MB（" + action + "）。\n\n"
                                + "操作期间将自动暂停安卓并调整镜像（约 20–60 秒，请勿断电），完成后自动重启回到桌面，所有应用与书籍均无损保留。",
                        "立即调整",
                        new Runnable() {
                            @Override public void run() {
                                showBusyNotice(ctx, "正在调整安卓空间",
                                        "正在安全停止安卓并调整空间至 " + finalMb + " MB...\n请勿断电，屏幕即将切换至进度条。");
                                KfbBridge.sendCmd("resizesys " + finalMb);
                            }
                        },
                        "取消"
                );
            }
        });

        updatePreview.run();
        dlg.show();
    }

    private static void addLegendSwatch(Context ctx, LinearLayout row, int fillColor, String label) {
        View sw = new View(ctx);
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(fillColor);
        gd.setStroke(Math.max(1, FlatUi.dp(ctx, 1)), Color.BLACK);
        sw.setBackground(gd);
        int sz = FlatUi.dp(ctx, 12);
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(sz, sz);
        if (row.getChildCount() > 0) slp.leftMargin = FlatUi.dp(ctx, 14);
        row.addView(sw, slp);

        TextView tv = new TextView(ctx);
        tv.setText(label);
        tv.setTextColor(Color.BLACK);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tlp.leftMargin = FlatUi.dp(ctx, 5);
        row.addView(tv, tlp);
    }

    /**
     * Flat monochrome/grayscale E-Ink Storage Preview Bar:
     * - [0 .. used]             : solid BLACK (used space)
     * - [used .. min(cur, tgt)] : pure WHITE (retained free space)
     * - delta region            : flat GRAY (#A0A0A0) with crisp divider (added or removed preview)
     */
    private static final class StoragePreviewBar extends View {
        private int usedMb = 0;
        private int curMb = 1280;
        private int targetMb = 1280;
        private final Paint pBlack = new Paint();
        private final Paint pGray = new Paint();
        private final Paint pStroke = new Paint();
        private final Paint pText = new Paint();

        StoragePreviewBar(Context ctx) {
            super(ctx);
            pBlack.setColor(Color.BLACK);
            pBlack.setStyle(Paint.Style.FILL);
            pGray.setColor(Color.rgb(160, 160, 160));
            pGray.setStyle(Paint.Style.FILL);
            pStroke.setColor(Color.BLACK);
            pStroke.setStyle(Paint.Style.STROKE);
            pStroke.setStrokeWidth(Math.max(2, FlatUi.dp(ctx, 2)));
            pText.setTextSize(TypedValue.applyDimension(
                    TypedValue.COMPLEX_UNIT_SP, 13, ctx.getResources().getDisplayMetrics()));
            pText.setTypeface(Typeface.DEFAULT_BOLD);
            pText.setFakeBoldText(true);
            pText.setAntiAlias(true);
            pText.setTextAlign(Paint.Align.CENTER);
        }

        void setValues(int used, int cur, int target) {
            this.usedMb = Math.max(0, used);
            this.curMb = Math.max(1, cur);
            this.targetMb = Math.max(1, target);
            invalidate();
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 4 || h <= 4) return;
            float sw = pStroke.getStrokeWidth();
            float half = sw / 2f;
            float innerW = w - sw * 2f;

            c.drawColor(Color.WHITE);

            int scaleMax = Math.max(curMb, targetMb);
            float usedX = sw + innerW * Math.min(1f, (float) usedMb / (float) scaleMax);
            float minCapX = sw + innerW * Math.min(1f, (float) Math.min(curMb, targetMb) / (float) scaleMax);

            // 1. Solid black for used space
            if (usedX > sw) {
                c.drawRect(sw, sw, usedX, h - sw, pBlack);
            }

            // 2. Flat gray for the pending delta (added or removed space)
            if (targetMb != curMb) {
                float grayStart = Math.max(usedX, minCapX);
                c.drawRect(grayStart, sw, w - sw, h - sw, pGray);
                // Crisp vertical boundary separating current vs preview delta
                c.drawLine(grayStart, sw, grayStart, h - sw, pStroke);
            }

            // 3. Crisp 2dp black outer frame
            c.drawRect(half, half, w - half, h - half, pStroke);

            // 4. Centered high-contrast capacity text
            String txt = targetMb + " MB";
            if (targetMb > curMb) txt = targetMb + " MB (+" + (targetMb - curMb) + ")";
            else if (targetMb < curMb) txt = targetMb + " MB (" + (targetMb - curMb) + ")";
            float cx = w / 2f;
            Paint.FontMetrics fm = pText.getFontMetrics();
            float cy = h / 2f - (fm.ascent + fm.descent) / 2f;

            c.save();
            c.clipRect(sw, sw, usedX, h - sw);
            pText.setColor(Color.WHITE);
            c.drawText(txt, cx, cy, pText);
            c.restore();

            c.save();
            c.clipRect(usedX, sw, w - sw, h - sw);
            pText.setColor(Color.BLACK);
            c.drawText(txt, cx, cy, pText);
            c.restore();
        }
    }

    // --- 5. Custom Home Panel Title ---
    private static void showCustomTitleDialog(final Context ctx, final Runnable onDone) {
        Map<String, String> set = KfbBridge.readSettings();
        final String curTitle = KfbBridge.getHomeTitle(set);

        final Dialog dlg = createFlatDialog(ctx, 0.86f, true);
        Window w = dlg.getWindow();
        if (w != null) {
            w.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);
            w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        }

        LinearLayout card = makeDialogCard(ctx, "自定义首页名称");

        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14));

        TextView tvHint = new TextView(ctx);
        tvHint.setText("修改首页左上角显示的名称（最多 16 个字，留空则恢复默认 kinadriod）：");
        tvHint.setTextColor(Color.BLACK);
        tvHint.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        body.addView(tvHint);

        final EditText et = new EditText(ctx);
        et.setText(curTitle);
        et.setSelection(curTitle.length());
        et.setSingleLine(true);
        et.setCursorVisible(false);
        et.setTextColor(Color.BLACK);
        et.setHint("kinadriod");
        et.setHintTextColor(Color.rgb(130, 130, 130));
        et.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        et.setFilters(new InputFilter[]{new InputFilter.LengthFilter(16)});
        GradientDrawable etBg = new GradientDrawable();
        etBg.setColor(Color.WHITE);
        etBg.setStroke(FlatUi.dp(ctx, 2), Color.BLACK);
        etBg.setCornerRadius(0);
        et.setBackground(etBg);
        et.setPadding(FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10));
        LinearLayout.LayoutParams etLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        etLp.topMargin = FlatUi.dp(ctx, 12);
        body.addView(et, etLp);

        LinearLayout btnRow = new LinearLayout(ctx);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        rowLp.topMargin = FlatUi.dp(ctx, 14);

        TextView btnReset = FlatUi.makeBtn(ctx, "恢复默认", false);
        TextView btnCancel = FlatUi.makeBtn(ctx, "取消", false);
        TextView btnSave = FlatUi.makeBtn(ctx, "保存", true);

        LinearLayout.LayoutParams b1 = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        LinearLayout.LayoutParams b2 = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        b2.leftMargin = FlatUi.dp(ctx, 6);
        LinearLayout.LayoutParams b3 = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
        b3.leftMargin = FlatUi.dp(ctx, 6);
        btnRow.addView(btnReset, b1);
        btnRow.addView(btnCancel, b2);
        btnRow.addView(btnSave, b3);
        body.addView(btnRow, rowLp);

        final Runnable hideIme = new Runnable() {
            @Override public void run() {
                try {
                    InputMethodManager imm = (InputMethodManager) ctx.getSystemService(Context.INPUT_METHOD_SERVICE);
                    if (imm != null && et.getWindowToken() != null) {
                        imm.hideSoftInputFromWindow(et.getWindowToken(), 0);
                    }
                } catch (Throwable ignored) {}
            }
        };

        btnReset.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                KfbBridge.applySetting("HOME_TITLE", "default");
                KioskActivity.notifyTitleChanged("kinadriod");
                dlg.dismiss();
                if (onDone != null) onDone.run();
            }
        });
        btnCancel.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                dlg.dismiss();
            }
        });
        btnSave.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                String raw = et.getText() != null ? et.getText().toString() : "";
                String clean = sanitizeTitle(raw);
                if (clean.isEmpty() || "kinadriod".equals(clean)) {
                    KfbBridge.applySetting("HOME_TITLE", "default");
                    KioskActivity.notifyTitleChanged("kinadriod");
                } else {
                    KfbBridge.applySetting("HOME_TITLE", clean);
                    KioskActivity.notifyTitleChanged(clean);
                }
                dlg.dismiss();
                if (onDone != null) onDone.run();
            }
        });

        card.addView(body);
        attachCompactCard(ctx, dlg, card, 0.86f, Gravity.TOP | Gravity.CENTER_HORIZONTAL, FlatUi.dp(ctx, 72));
        dlg.setOnDismissListener(new DialogInterface.OnDismissListener() {
            @Override public void onDismiss(DialogInterface d) {
                hideIme.run();
                KfbBridge.sendCmd("typing 0");
            }
        });
        KfbBridge.sendCmd("typing 1");
        dlg.show();
        et.requestFocus();
    }

    // --- 6. Desktop Beautification Settings (0% extra battery, instant live update) ---
    private static void showDesktopBeautifyDialog(final Context ctx, final Runnable onDone) {
        Map<String, String> set = KfbBridge.readSettings();
        final int[] radius = new int[] { KfbBridge.getHomeCardRadius(set) > 0 ? 10 : 0 };
        final boolean[] border = new boolean[] { KfbBridge.getHomeCardBorder(set) };
        final int[] alpha = new int[] { KfbBridge.getHomeCardAlpha(set) };
        final int[] bgAlpha = new int[] { KfbBridge.getHomeBgAlpha(set) };
        final List<KfbBridge.CardCfg> cards = KfbBridge.parseHomeCards(set);

        final Dialog dlg = createFlatDialog(ctx, 0.90f, true);
        LinearLayout card = makeDialogCard(ctx, "桌面美化设置");

        ScrollView sv = new ScrollView(ctx);
        sv.setVerticalScrollBarEnabled(true);
        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 14));

        // 1) Corner Radius & Border Row
        TextView lblStyle = makeSectionLabel(ctx, "卡片边角与边框（对设为「底色」的卡片生效）", 0);
        body.addView(lblStyle);

        LinearLayout styleRow = new LinearLayout(ctx);
        styleRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams srLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        srLp.topMargin = FlatUi.dp(ctx, 6);

        final TextView btnSq = FlatUi.makeBtn(ctx, "方角", radius[0] == 0);
        final TextView btnRd = FlatUi.makeBtn(ctx, "圆角", radius[0] > 0);
        final TextView btnBdrOn = FlatUi.makeBtn(ctx, "有边框", border[0]);
        final TextView btnBdrOff = FlatUi.makeBtn(ctx, "无边框", !border[0]);
        btnSq.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        btnRd.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        btnBdrOn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        btnBdrOff.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        addEqualRow(ctx, styleRow, 6, btnSq, btnRd, btnBdrOn, btnBdrOff);
        body.addView(styleRow, srLp);

        // 2) White Background Opacity Bar (0 - 100%)
        TextView lblAlpha = makeSectionLabel(ctx, "卡片白底不透明度（搭配桌面背景图片使用）", 12);
        body.addView(lblAlpha);

        LinearLayout alphaRow = new LinearLayout(ctx);
        alphaRow.setOrientation(LinearLayout.HORIZONTAL);
        alphaRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams arLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        arLp.topMargin = FlatUi.dp(ctx, 6);

        TextView btnADn = FlatUi.makeBtn(ctx, "－", false);
        btnADn.setPadding(FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8));
        alphaRow.addView(btnADn);

        final FlatUi.FlatProgressBar alphaBar = new FlatUi.FlatProgressBar(ctx);
        alphaBar.setLabelPrefix("白底");
        alphaBar.setMax(100);
        alphaBar.setLevel(alpha[0]);
        LinearLayout.LayoutParams abLp = new LinearLayout.LayoutParams(0, FlatUi.dp(ctx, 36), 1.0f);
        abLp.leftMargin = FlatUi.dp(ctx, 6);
        abLp.rightMargin = FlatUi.dp(ctx, 6);
        alphaRow.addView(alphaBar, abLp);

        TextView btnAUp = FlatUi.makeBtn(ctx, "＋", false);
        btnAUp.setPadding(FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8));
        alphaRow.addView(btnAUp);
        body.addView(alphaRow, arLp);

        // 2b) Desktop Background Wallpaper Opacity Bar (0 - 100%, default 30%)
        TextView lblBgAlpha = makeSectionLabel(ctx, "桌面背景透明度（默认 30%，数值越小越淡）", 10);
        body.addView(lblBgAlpha);

        LinearLayout bgAlphaRow = new LinearLayout(ctx);
        bgAlphaRow.setOrientation(LinearLayout.HORIZONTAL);
        bgAlphaRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        barLp.topMargin = FlatUi.dp(ctx, 6);

        TextView btnBgDn = FlatUi.makeBtn(ctx, "－", false);
        btnBgDn.setPadding(FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8));
        bgAlphaRow.addView(btnBgDn);

        final FlatUi.FlatProgressBar bgAlphaBar = new FlatUi.FlatProgressBar(ctx);
        bgAlphaBar.setLabelPrefix("壁纸");
        bgAlphaBar.setMax(100);
        bgAlphaBar.setLevel(bgAlpha[0]);
        LinearLayout.LayoutParams bgbLp = new LinearLayout.LayoutParams(0, FlatUi.dp(ctx, 36), 1.0f);
        bgbLp.leftMargin = FlatUi.dp(ctx, 6);
        bgbLp.rightMargin = FlatUi.dp(ctx, 6);
        bgAlphaRow.addView(bgAlphaBar, bgbLp);

        TextView btnBgUp = FlatUi.makeBtn(ctx, "＋", false);
        btnBgUp.setPadding(FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 12), FlatUi.dp(ctx, 8));
        bgAlphaRow.addView(btnBgUp);
        body.addView(bgAlphaRow, barLp);

        // 3) Quick shortcuts: Desktop Background + Custom Motto
        LinearLayout quickRow = new LinearLayout(ctx);
        quickRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams qrLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        qrLp.topMargin = FlatUi.dp(ctx, 12);

        TextView btnBg = FlatUi.makeBtn(ctx, "桌面背景图片", false);
        btnBg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        TextView btnMotto = FlatUi.makeBtn(ctx, "每日格言设置", false);
        btnMotto.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        addEqualRow(ctx, quickRow, 8, btnBg, btnMotto);
        body.addView(quickRow, qrLp);

        // 4) Cards Visibility, Solid/Transparent & Order List
        TextView lblCards = makeSectionLabel(ctx, "卡片开关 · 底色/透明 · 上下顺序（点击名称开关）", 12);
        body.addView(lblCards);

        final LinearLayout cardListBox = new LinearLayout(ctx);
        cardListBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams clLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        clLp.topMargin = FlatUi.dp(ctx, 6);
        body.addView(cardListBox, clLp);

        // 5) Bottom Reset & Done Row
        LinearLayout footRow = new LinearLayout(ctx);
        footRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams frLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        frLp.topMargin = FlatUi.dp(ctx, 14);
        TextView btnReset = FlatUi.makeBtn(ctx, "恢复默认", false);
        TextView btnDone = FlatUi.makeBtn(ctx, "完成", true);
        addEqualRow(ctx, footRow, 8, btnReset, btnDone);
        body.addView(footRow, frLp);

        sv.addView(body);
        DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
        int maxH = Math.round(dm.heightPixels * 0.78f);
        card.addView(sv, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        final Runnable persist = new Runnable() {
            @Override public void run() {
                KfbBridge.applySettings(
                        "HOME_BG_ALPHA", String.valueOf(bgAlpha[0]),
                        "HOME_CARD_RADIUS", String.valueOf(radius[0]),
                        "HOME_CARD_BORDER", border[0] ? "1" : "0",
                        "HOME_CARD_ALPHA", String.valueOf(alpha[0]),
                        "HOME_CARDS", KfbBridge.encodeHomeCards(cards)
                );
                KioskActivity.notifyHomeChanged();
            }
        };

        final Runnable[] renderRef = new Runnable[1];
        renderRef[0] = new Runnable() {
            @Override public void run() {
                FlatUi.styleBtn(ctx, btnSq, radius[0] == 0);
                FlatUi.styleBtn(ctx, btnRd, radius[0] > 0);
                FlatUi.styleBtn(ctx, btnBdrOn, border[0]);
                FlatUi.styleBtn(ctx, btnBdrOff, !border[0]);
                alphaBar.setLevel(alpha[0]);
                bgAlphaBar.setLevel(bgAlpha[0]);

                cardListBox.removeAllViews();
                for (int i = 0; i < cards.size(); i++) {
                    final int idx = i;
                    final KfbBridge.CardCfg c = cards.get(i);

                    LinearLayout row = new LinearLayout(ctx);
                    row.setOrientation(LinearLayout.HORIZONTAL);
                    row.setGravity(Gravity.CENTER_VERTICAL);
                    GradientDrawable rbg = new GradientDrawable();
                    rbg.setColor(Color.WHITE);
                    rbg.setStroke(Math.max(1, FlatUi.dp(ctx, 1)), Color.BLACK);
                    row.setBackground(rbg);
                    row.setPadding(FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 6), FlatUi.dp(ctx, 6), FlatUi.dp(ctx, 6));

                    TextView tvName = new TextView(ctx);
                    tvName.setText((c.visible ? "■ " : "□ ") + KfbBridge.cardLabel(c.id));
                    tvName.setTextColor(c.visible ? Color.BLACK : Color.rgb(120, 120, 120));
                    tvName.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
                    tvName.setTypeface(c.visible ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
                    tvName.setSingleLine(true);
                    tvName.setPadding(FlatUi.dp(ctx, 2), FlatUi.dp(ctx, 4), FlatUi.dp(ctx, 4), FlatUi.dp(ctx, 4));
                    tvName.setOnClickListener(new View.OnClickListener() {
                        @Override public void onClick(View v) {
                            if (c.visible) {
                                int visCnt = 0;
                                for (int j = 0; j < cards.size(); j++) if (cards.get(j).visible) visCnt++;
                                if (visCnt <= 1) return;
                            }
                            c.visible = !c.visible;
                            persist.run();
                            renderRef[0].run();
                        }
                    });
                    row.addView(tvName, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));

                    TextView btnSolid = FlatUi.makeBtn(ctx, c.solid ? "底色" : "透明", c.solid);
                    btnSolid.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
                    btnSolid.setPadding(FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4));
                    btnSolid.setOnClickListener(new View.OnClickListener() {
                        @Override public void onClick(View v) {
                            c.solid = !c.solid;
                            persist.run();
                            renderRef[0].run();
                        }
                    });
                    row.addView(btnSolid);

                    TextView btnUp = FlatUi.makeBtn(ctx, "↑", false);
                    btnUp.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
                    btnUp.setPadding(FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4));
                    btnUp.setAlpha(idx > 0 ? 1.0f : 0.35f);
                    btnUp.setOnClickListener(new View.OnClickListener() {
                        @Override public void onClick(View v) {
                            if (idx <= 0) return;
                            KfbBridge.CardCfg tmp = cards.get(idx - 1);
                            cards.set(idx - 1, cards.get(idx));
                            cards.set(idx, tmp);
                            persist.run();
                            renderRef[0].run();
                        }
                    });
                    LinearLayout.LayoutParams ulp = new LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
                    ulp.leftMargin = FlatUi.dp(ctx, 4);
                    row.addView(btnUp, ulp);

                    TextView btnDn = FlatUi.makeBtn(ctx, "↓", false);
                    btnDn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
                    btnDn.setPadding(FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4), FlatUi.dp(ctx, 8), FlatUi.dp(ctx, 4));
                    btnDn.setAlpha(idx < cards.size() - 1 ? 1.0f : 0.35f);
                    btnDn.setOnClickListener(new View.OnClickListener() {
                        @Override public void onClick(View v) {
                            if (idx >= cards.size() - 1) return;
                            KfbBridge.CardCfg tmp = cards.get(idx + 1);
                            cards.set(idx + 1, cards.get(idx));
                            cards.set(idx, tmp);
                            persist.run();
                            renderRef[0].run();
                        }
                    });
                    LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
                    dlp.leftMargin = FlatUi.dp(ctx, 4);
                    row.addView(btnDn, dlp);

                    LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
                    if (i > 0) rlp.topMargin = FlatUi.dp(ctx, 5);
                    cardListBox.addView(row, rlp);
                }
            }
        };

        btnSq.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { radius[0] = 0; persist.run(); renderRef[0].run(); }
        });
        btnRd.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { radius[0] = 10; persist.run(); renderRef[0].run(); }
        });
        btnBdrOn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { border[0] = true; persist.run(); renderRef[0].run(); }
        });
        btnBdrOff.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { border[0] = false; persist.run(); renderRef[0].run(); }
        });
        btnADn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                alpha[0] = Math.max(0, alpha[0] - 10);
                persist.run();
                renderRef[0].run();
            }
        });
        btnAUp.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                alpha[0] = Math.min(100, alpha[0] + 10);
                persist.run();
                renderRef[0].run();
            }
        });
        alphaBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) {
                    alpha[0] = lv;
                    if (commit) persist.run();
                }
            }
        });
        btnBgDn.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                bgAlpha[0] = Math.max(0, bgAlpha[0] - 10);
                persist.run();
                renderRef[0].run();
            }
        });
        btnBgUp.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                bgAlpha[0] = Math.min(100, bgAlpha[0] + 10);
                persist.run();
                renderRef[0].run();
            }
        });
        bgAlphaBar.setOnLevelChangeListener(new FlatUi.FlatProgressBar.OnLevelChangeListener() {
            @Override public void onLevelChanged(int lv, boolean fromUser, boolean commit) {
                if (fromUser) {
                    bgAlpha[0] = lv;
                    if (commit) persist.run();
                }
            }
        });
        btnBg.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                FlatUi.showHomeBgPicker(ctx, null);
            }
        });
        btnMotto.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                showCustomMottoDialog(ctx, null);
            }
        });
        btnReset.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                radius[0] = 10;
                border[0] = true;
                alpha[0] = 100;
                bgAlpha[0] = 30;
                cards.clear();
                cards.addAll(KfbBridge.parseHomeCards(null));
                KfbBridge.applySettings(
                        "HOME_BG", "default",
                        "HOME_BG_ALPHA", "30",
                        "HOME_CARD_RADIUS", "10",
                        "HOME_CARD_BORDER", "1",
                        "HOME_CARD_ALPHA", "100",
                        "HOME_CARDS", KfbBridge.DEFAULT_HOME_CARDS,
                        "HOME_MOTTO", "default"
                );
                KioskActivity.notifyHomeChanged();
                renderRef[0].run();
            }
        });
        btnDone.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                dlg.dismiss();
                if (onDone != null) onDone.run();
            }
        });

        renderRef[0].run();
        attachCompactCard(ctx, dlg, card, 0.90f, Gravity.CENTER, 0);
        Window dw = dlg.getWindow();
        if (dw != null) {
            WindowManager.LayoutParams lp = dw.getAttributes();
            if (lp.height > maxH) lp.height = maxH;
            dw.setAttributes(lp);
        }
        dlg.show();
    }

    private static void showCustomMottoDialog(final Context ctx, final Runnable onDone) {
        Map<String, String> set = KfbBridge.readSettings();
        final String curMotto = KfbBridge.getHomeMotto(set);

        final Dialog dlg = createFlatDialog(ctx, 0.86f, true);
        Window w = dlg.getWindow();
        if (w != null) {
            w.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);
            w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        }

        LinearLayout card = makeDialogCard(ctx, "每日格言设置");
        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 14));

        TextView tvHint = new TextView(ctx);
        tvHint.setText("输入自己喜欢的句子（最多 48 字）；留空或点「随机诗句」则自动轮换内置古诗词：");
        tvHint.setTextColor(Color.BLACK);
        tvHint.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        body.addView(tvHint);

        final EditText et = new EditText(ctx);
        et.setText(curMotto);
        et.setSelection(curMotto.length());
        et.setSingleLine(true);
        et.setCursorVisible(false);
        et.setTextColor(Color.BLACK);
        et.setHint("留空显示随机古诗词");
        et.setHintTextColor(Color.rgb(130, 130, 130));
        et.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        et.setFilters(new InputFilter[] { new InputFilter.LengthFilter(48) });
        GradientDrawable etBg = new GradientDrawable();
        etBg.setColor(Color.WHITE);
        etBg.setStroke(FlatUi.dp(ctx, 2), Color.BLACK);
        etBg.setCornerRadius(0);
        et.setBackground(etBg);
        et.setPadding(FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 10));
        LinearLayout.LayoutParams etLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        etLp.topMargin = FlatUi.dp(ctx, 12);
        body.addView(et, etLp);

        LinearLayout btnRow = new LinearLayout(ctx);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        rowLp.topMargin = FlatUi.dp(ctx, 14);

        TextView btnRand = FlatUi.makeBtn(ctx, "随机诗句", false);
        TextView btnCancel = FlatUi.makeBtn(ctx, "取消", false);
        TextView btnSave = FlatUi.makeBtn(ctx, "保存", true);
        addEqualRow(ctx, btnRow, 6, btnRand, btnCancel, btnSave);
        body.addView(btnRow, rowLp);

        final Runnable hideIme = new Runnable() {
            @Override public void run() {
                try {
                    InputMethodManager imm = (InputMethodManager) ctx.getSystemService(Context.INPUT_METHOD_SERVICE);
                    if (imm != null && et.getWindowToken() != null) {
                        imm.hideSoftInputFromWindow(et.getWindowToken(), 0);
                    }
                } catch (Throwable ignored) {}
            }
        };

        btnRand.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                KfbBridge.applySetting("HOME_MOTTO", "default");
                KioskActivity.notifyHomeChanged();
                dlg.dismiss();
                if (onDone != null) onDone.run();
            }
        });
        btnCancel.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                dlg.dismiss();
            }
        });
        btnSave.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                hideIme.run();
                String raw = et.getText() != null ? et.getText().toString() : "";
                String clean = sanitizeText(raw, 48);
                KfbBridge.applySetting("HOME_MOTTO", clean.isEmpty() ? "default" : clean);
                KioskActivity.notifyHomeChanged();
                dlg.dismiss();
                if (onDone != null) onDone.run();
            }
        });

        card.addView(body);
        attachCompactCard(ctx, dlg, card, 0.86f, Gravity.TOP | Gravity.CENTER_HORIZONTAL, FlatUi.dp(ctx, 72));
        dlg.setOnDismissListener(new DialogInterface.OnDismissListener() {
            @Override public void onDismiss(DialogInterface d) {
                hideIme.run();
                KfbBridge.sendCmd("typing 0");
            }
        });
        KfbBridge.sendCmd("typing 1");
        dlg.show();
        et.requestFocus();
    }

    private static TextView makeSectionLabel(Context ctx, String text, int topMarginDp) {
        TextView tv = new TextView(ctx);
        tv.setText(text);
        tv.setTextColor(Color.BLACK);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        tv.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        if (topMarginDp > 0) lp.topMargin = FlatUi.dp(ctx, topMarginDp);
        tv.setLayoutParams(lp);
        return tv;
    }

    private static void addEqualRow(Context ctx, LinearLayout row, int gapDp, TextView... views) {
        for (int i = 0; i < views.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
            if (i > 0) lp.leftMargin = FlatUi.dp(ctx, gapDp);
            row.addView(views[i], lp);
        }
    }

    private static String sanitizeText(String s, int maxLen) {
        if (s == null) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\'' || c == '"' || c == '$' || c == '`' || c == '\\' || c == '\r' || c == '\n') continue;
            sb.append(c);
        }
        String res = sb.toString().trim();
        if (res.length() > maxLen) res = res.substring(0, maxLen);
        return res;
    }

    private static void showBusyNotice(Context ctx, String title, String msg) {
        try {
            Dialog dlg = createFlatDialog(ctx, 0.84f, false);
            LinearLayout card = makeDialogCard(ctx, title);
            TextView tv = new TextView(ctx);
            tv.setText(msg);
            tv.setTextColor(Color.BLACK);
            tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
            tv.setLineSpacing(FlatUi.dp(ctx, 4), 1.0f);
            tv.setPadding(FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 18), FlatUi.dp(ctx, 16), FlatUi.dp(ctx, 18));
            card.addView(tv);
            attachCompactCard(ctx, dlg, card, 0.84f, Gravity.CENTER, 0);
            dlg.show();
        } catch (Throwable ignored) {}
    }

    private static String sanitizeTitle(String s) {
        if (s == null) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\'' || c == '"' || c == '$' || c == '`' || c == '\\' || c == '\r' || c == '\n') continue;
            sb.append(c);
        }
        String res = sb.toString().trim();
        if (res.length() > 16) res = res.substring(0, 16);
        return res;
    }

    // --- Shared Compact Opaque Flat E-Ink Dialog Chrome (zero full-screen alpha-blend!) ---
    private static Dialog createFlatDialog(Context ctx, float widthFraction, boolean cancelOutside) {
        Dialog dlg = new Dialog(ctx, android.R.style.Theme_Translucent_NoTitleBar);
        dlg.setCanceledOnTouchOutside(cancelOutside);
        Window w = dlg.getWindow();
        if (w != null) {
            if (!(ctx instanceof Activity)) {
                w.setType(WindowManager.LayoutParams.TYPE_SYSTEM_ALERT);
            }
            w.setFormat(PixelFormat.OPAQUE);
            w.setBackgroundDrawableResource(android.R.color.white);
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.windowAnimations = 0;
            w.setAttributes(lp);
        }
        return dlg;
    }

    private static LinearLayout makeDialogCard(Context ctx, String title) {
        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.WHITE);
        cardBg.setStroke(FlatUi.dp(ctx, 2), Color.BLACK);
        cardBg.setCornerRadius(0);
        card.setBackground(cardBg);
        card.setClickable(true);

        TextView tvTitle = new TextView(ctx);
        tvTitle.setText(title);
        tvTitle.setTextColor(Color.WHITE);
        tvTitle.setBackgroundColor(Color.BLACK);
        tvTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        tvTitle.setTypeface(Typeface.DEFAULT_BOLD);
        tvTitle.setPadding(FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 10), FlatUi.dp(ctx, 14), FlatUi.dp(ctx, 10));
        card.addView(tvTitle);
        return card;
    }

    private static void attachCardToDialog(Context ctx, final Dialog dlg, LinearLayout card,
                                           float widthFraction, final boolean cancelOutside) {
        attachCompactCard(ctx, dlg, card, widthFraction, Gravity.CENTER, 0);
    }

    private static void attachCompactCard(Context ctx, final Dialog dlg, LinearLayout card,
                                          float widthFraction, int gravity, int topOffsetPx) {
        DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
        int cardW = Math.round(dm.widthPixels * widthFraction);
        dlg.setContentView(card);
        Window w = dlg.getWindow();
        if (w != null) {
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.width = cardW;
            lp.height = WindowManager.LayoutParams.WRAP_CONTENT;
            lp.gravity = gravity;
            lp.y = topOffsetPx;
            lp.windowAnimations = 0;
            w.setAttributes(lp);
        }
    }

    private static int parseInt(String s, int def) {
        if (s == null) return def;
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }
}
