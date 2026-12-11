package com.veradroid.mini;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/**
 * Shared 100% flat monochrome E-Ink UI helpers (zero 3D bevels, zero gradients, zero shadows).
 */
final class FlatUi {
    private FlatUi() {}

    static int dp(Context ctx, int v) {
        return Math.round(v * ctx.getResources().getDisplayMetrics().density);
    }

    static TextView makeBtn(Context ctx, String text, boolean active) {
        TextView tv = new TextView(ctx);
        tv.setText(text);
        tv.setGravity(Gravity.CENTER);
        tv.setSingleLine(true);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        tv.setTypeface(Typeface.DEFAULT_BOLD);
        tv.getPaint().setFakeBoldText(true);
        tv.setPadding(dp(ctx, 8), dp(ctx, 10), dp(ctx, 8), dp(ctx, 10));
        styleBtn(ctx, tv, active);
        return tv;
    }

    static void styleBtn(Context ctx, TextView tv, boolean active) {
        if (tv == null) return;
        tv.setTextColor(active ? Color.WHITE : Color.BLACK);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(active ? Color.BLACK : Color.WHITE);
        bg.setStroke(dp(ctx, 2), Color.BLACK);
        bg.setCornerRadius(0);
        tv.setBackground(bg);
    }

    /** Momentary B/W inversion while finger is pressed down (rests white, flashes black only on press). */
    static void attachPressInvert(final Context ctx, final TextView tv) {
        if (tv == null) return;
        tv.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent ev) {
                int act = ev.getActionMasked();
                if (act == MotionEvent.ACTION_DOWN) {
                    styleBtn(ctx, tv, true);
                } else if (act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL) {
                    styleBtn(ctx, tv, false);
                }
                return false;
            }
        });
    }

    static View makeDivider(Context ctx, int topMarginDp) {
        View v = new View(ctx);
        v.setBackgroundColor(Color.BLACK);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, Math.max(2, dp(ctx, 2)));
        if (topMarginDp > 0) lp.topMargin = dp(ctx, topMarginDp);
        v.setLayoutParams(lp);
        return v;
    }

    /**
     * 100% Flat E-Ink Backlight Progress Bar (replaces Android 3D SeekBar).
     * Pure white track, sharp 2dp black border, solid flat black fill, tap or drag to adjust.
     */
    static final class FlatProgressBar extends View {
        interface OnLevelChangeListener {
            void onLevelChanged(int level, boolean fromUser, boolean commit);
        }

        private int max = 24;
        private int level = 0;
        private OnLevelChangeListener listener;
        private final Paint pFill = new Paint();
        private final Paint pStroke = new Paint();
        private final Paint pTick = new Paint();
        private final Paint pText = new Paint();

        FlatProgressBar(Context ctx) {
            super(ctx);
            pFill.setColor(Color.BLACK);
            pFill.setStyle(Paint.Style.FILL);
            pStroke.setColor(Color.BLACK);
            pStroke.setStyle(Paint.Style.STROKE);
            pStroke.setStrokeWidth(Math.max(2, dp(ctx, 2)));
            pTick.setColor(Color.BLACK);
            pTick.setStrokeWidth(Math.max(1, dp(ctx, 1)));
            pText.setTextSize(TypedValue.applyDimension(
                    TypedValue.COMPLEX_UNIT_SP, 14, ctx.getResources().getDisplayMetrics()));
            pText.setTypeface(Typeface.DEFAULT_BOLD);
            pText.setFakeBoldText(true);
            pText.setAntiAlias(true);
            pText.setTextAlign(Paint.Align.CENTER);
        }

        void setMax(int m) {
            max = Math.max(1, m);
            if (level > max) level = max;
            invalidate();
        }

        private String labelPrefix = "背光";

        void setLabelPrefix(String prefix) {
            if (prefix != null && !prefix.isEmpty()) {
                labelPrefix = prefix;
                invalidate();
            }
        }

        void setLevel(int lv) {
            level = Math.max(0, Math.min(max, lv));
            invalidate();
        }

        int getLevel() {
            return level;
        }

        void setOnLevelChangeListener(OnLevelChangeListener l) {
            listener = l;
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            int desiredH = dp(getContext(), 38);
            int h = resolveSize(desiredH, heightMeasureSpec);
            int w = MeasureSpec.getSize(widthMeasureSpec);
            setMeasuredDimension(w, h);
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 4 || h <= 4) return;
            float sw = pStroke.getStrokeWidth();
            float half = sw / 2f;

            // Pure white flat background
            c.drawColor(Color.WHITE);

            // Solid flat black fill bar
            float innerW = w - sw * 2f;
            float ratio = max > 0 ? ((float) level / (float) max) : 0f;
            float fillRight = sw + innerW * ratio;
            if (fillRight > sw) {
                c.drawRect(sw, sw, fillRight, h - sw, pFill);
            }

            // Minimalist flat tick marks along bottom edge (4 segments)
            for (int i = 1; i < 4; i++) {
                float tx = sw + innerW * i / 4f;
                pTick.setColor(tx < fillRight ? Color.WHITE : Color.BLACK);
                c.drawLine(tx, h - sw - dp(getContext(), 6), tx, h - sw, pTick);
            }

            // Crisp 2dp black outer frame (0dp corners)
            c.drawRect(half, half, w - half, h - half, pStroke);

            // Centered flat level text with automatic B/W contrast
            String label = level <= 0 ? (labelPrefix + " 关 (0/" + max + ")") : (labelPrefix + " " + level + " / " + max);
            float cx = w / 2f;
            Paint.FontMetrics fm = pText.getFontMetrics();
            float cy = h / 2f - (fm.ascent + fm.descent) / 2f;
            // Draw black text clipped to unfilled area, white text clipped to filled area
            c.save();
            c.clipRect(sw, sw, fillRight, h - sw);
            pText.setColor(Color.WHITE);
            c.drawText(label, cx, cy, pText);
            c.restore();

            c.save();
            c.clipRect(fillRight, sw, w - sw, h - sw);
            pText.setColor(Color.BLACK);
            c.drawText(label, cx, cy, pText);
            c.restore();
        }

        @Override
        public boolean onTouchEvent(MotionEvent ev) {
            int act = ev.getActionMasked();
            if (act == MotionEvent.ACTION_DOWN || act == MotionEvent.ACTION_MOVE || act == MotionEvent.ACTION_UP) {
                if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
                int w = getWidth();
                if (w > 0) {
                    float x = Math.max(0f, Math.min(w, ev.getX()));
                    int next = Math.round(x * max / w);
                    next = Math.max(0, Math.min(max, next));
                    boolean changed = (next != level);
                    level = next;
                    if (changed) invalidate();
                    if (listener != null && (changed || act == MotionEvent.ACTION_UP)) {
                        listener.onLevelChanged(level, true, act == MotionEvent.ACTION_UP);
                    }
                }
                return true;
            }
            return super.onTouchEvent(ev);
        }
    }

    /**
     * Razor-flat pure monochrome geometric E-Ink app icon (drawn with Canvas, zero bitmaps/3D).
     */
    static final class FlatIconView extends View {
        static final int KIND_BOOK = 1;
        static final int KIND_GLOBE = 2;
        static final int KIND_KEYBOARD = 3;
        static final int KIND_APP = 4;

        private final int kind;
        private boolean inverted = false;
        private final Paint pStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pFill = new Paint(Paint.ANTI_ALIAS_FLAG);

        FlatIconView(Context ctx, int kind) {
            super(ctx);
            this.kind = kind;
            pStroke.setStyle(Paint.Style.STROKE);
            pStroke.setStrokeWidth(Math.max(2, dp(ctx, 2)));
            pStroke.setStrokeCap(Paint.Cap.SQUARE);
            pStroke.setStrokeJoin(Paint.Join.MITER);
            pFill.setStyle(Paint.Style.FILL);
        }

        void setInverted(boolean inv) {
            if (inverted != inv) {
                inverted = inv;
                invalidate();
            }
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;
            int fg = inverted ? Color.WHITE : Color.BLACK;
            int bg = inverted ? Color.BLACK : Color.WHITE;
            pStroke.setColor(fg);
            pFill.setColor(fg);

            float size = Math.min(w, h) * 0.72f;
            float left = (w - size) / 2f;
            float top = (h - size) / 2f;
            float right = left + size;
            float bottom = top + size;
            float cx = w / 2f;
            float cy = h / 2f;

            if (kind == KIND_BOOK) {
                // Flat open book + bookmark ribbon
                float bh = size * 0.84f;
                float bt = cy - bh / 2f;
                float bb = cy + bh / 2f;
                c.drawRect(left, bt, cx, bb, pStroke);
                c.drawRect(cx, bt, right, bb, pStroke);
                // Bookmark ribbon on right page
                float rx0 = cx + size * 0.24f;
                float rx1 = cx + size * 0.37f;
                float ry1 = bt + bh * 0.34f;
                c.drawRect(rx0, bt, rx1, ry1, pFill);
                Path notch = new Path();
                notch.moveTo(rx0, ry1);
                notch.lineTo((rx0 + rx1) / 2f, ry1 - bh * 0.08f);
                notch.lineTo(rx1, ry1);
                notch.close();
                pFill.setColor(bg);
                c.drawPath(notch, pFill);
                pFill.setColor(fg);
                // Text lines left page
                float lx0 = left + size * 0.11f;
                float lx1 = cx - size * 0.11f;
                for (int i = 0; i < 4; i++) {
                    float ly = bt + bh * (0.24f + i * 0.17f);
                    c.drawLine(lx0, ly, lx1, ly, pStroke);
                }
                // Text lines right page
                float rlx0 = cx + size * 0.11f;
                float rlx1 = right - size * 0.11f;
                for (int i = 0; i < 3; i++) {
                    float ly = bt + bh * (0.46f + i * 0.17f);
                    c.drawLine(rlx0, ly, rlx1, ly, pStroke);
                }
            } else if (kind == KIND_GLOBE) {
                // Flat minimalist globe
                float r = size * 0.48f;
                c.drawCircle(cx, cy, r, pStroke);
                c.drawOval(new RectF(cx - r * 0.48f, cy - r, cx + r * 0.48f, cy + r), pStroke);
                c.drawLine(cx, cy - r, cx, cy + r, pStroke);
                c.drawLine(cx - r, cy, cx + r, cy, pStroke);
                float dx = r * 0.86f;
                float dy = r * 0.46f;
                c.drawLine(cx - dx, cy - dy, cx + dx, cy - dy, pStroke);
                c.drawLine(cx - dx, cy + dy, cx + dx, cy + dy, pStroke);
            } else if (kind == KIND_KEYBOARD) {
                // Flat minimalist keyboard grid
                float kh = size * 0.68f;
                float kt = cy - kh / 2f;
                float kb = cy + kh / 2f;
                c.drawRect(left, kt, right, kb, pStroke);
                float pad = size * 0.11f;
                float gap = size * 0.06f;
                float kw = (size - pad * 2f - gap * 3f) / 4f;
                float keyH = (kh - pad * 2f - gap * 2f) / 3f;
                // Top 2 rows: 4 flat keys each
                for (int row = 0; row < 2; row++) {
                    float y0 = kt + pad + row * (keyH + gap);
                    for (int col = 0; col < 4; col++) {
                        float x0 = left + pad + col * (kw + gap);
                        c.drawRect(x0, y0, x0 + kw, y0 + keyH, pFill);
                    }
                }
                // Bottom row: wide spacebar
                float sy0 = kt + pad + 2 * (keyH + gap);
                c.drawRect(left + pad + kw * 0.5f, sy0, right - pad - kw * 0.5f, sy0 + keyH, pFill);
            } else {
                // Generic flat minimalist app tile (2x2 clean grid)
                float pad = size * 0.08f;
                float gap = size * 0.12f;
                float cell = (size - pad * 2f - gap) / 2f;
                for (int r = 0; r < 2; r++) {
                    for (int col = 0; col < 2; col++) {
                        float x0 = left + pad + col * (cell + gap);
                        float y0 = top + pad + r * (cell + gap);
                        c.drawRect(x0, y0, x0 + cell, y0 + cell, pStroke);
                    }
                }
            }
        }
    }

    /**
     * Crisp borderless monochrome geometric icon for the 4 top-right desktop header buttons.
     */
    static final class HeaderIconView extends View {
        static final int KIND_APPS = 1;
        static final int KIND_UPDATE = 2;
        static final int KIND_PANEL = 3;
        static final int KIND_KINDLE = 4;

        private final int kind;
        private boolean inverted = false;
        private final Paint pStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pFill = new Paint(Paint.ANTI_ALIAS_FLAG);

        HeaderIconView(Context ctx, int kind) {
            super(ctx);
            this.kind = kind;
            pStroke.setStyle(Paint.Style.STROKE);
            pStroke.setStrokeWidth(Math.max(2f, dp(ctx, 2) * 0.9f));
            pStroke.setStrokeCap(Paint.Cap.SQUARE);
            pStroke.setStrokeJoin(Paint.Join.MITER);
            pFill.setStyle(Paint.Style.FILL);
        }

        void setInverted(boolean inv) {
            if (inverted != inv) {
                inverted = inv;
                invalidate();
            }
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;
            int fg = inverted ? Color.WHITE : Color.BLACK;
            pStroke.setColor(fg);
            pFill.setColor(fg);

            float s = Math.min(w, h);
            float u = s / 24f;
            float ox = (w - s) / 2f;
            float oy = (h - s) / 2f;

            if (kind == KIND_APPS) {
                // 2x2 crisp square grid
                c.drawRect(ox + 4 * u, oy + 4 * u, ox + 10.5f * u, oy + 10.5f * u, pStroke);
                c.drawRect(ox + 13.5f * u, oy + 4 * u, ox + 20 * u, oy + 10.5f * u, pStroke);
                c.drawRect(ox + 4 * u, oy + 13.5f * u, ox + 10.5f * u, oy + 20 * u, pStroke);
                c.drawRect(ox + 13.5f * u, oy + 13.5f * u, ox + 20 * u, oy + 20 * u, pStroke);
            } else if (kind == KIND_UPDATE) {
                // Circular refresh arc + arrow head
                RectF arc = new RectF(ox + 4.5f * u, oy + 4.5f * u, ox + 19.5f * u, oy + 19.5f * u);
                c.drawArc(arc, 15f, 300f, false, pStroke);
                Path arr = new Path();
                arr.moveTo(ox + 19.5f * u, oy + 4.5f * u);
                arr.lineTo(ox + 19.5f * u, oy + 9.5f * u);
                arr.lineTo(ox + 14.5f * u, oy + 9.5f * u);
                c.drawPath(arr, pStroke);
            } else if (kind == KIND_PANEL) {
                // 3 horizontal sliders
                c.drawLine(ox + 4 * u, oy + 7 * u, ox + 20 * u, oy + 7 * u, pStroke);
                c.drawLine(ox + 4 * u, oy + 12 * u, ox + 20 * u, oy + 12 * u, pStroke);
                c.drawLine(ox + 4 * u, oy + 17 * u, ox + 20 * u, oy + 17 * u, pStroke);
                c.drawRect(ox + 7.5f * u, oy + 5.2f * u, ox + 10.5f * u, oy + 8.8f * u, pFill);
                c.drawRect(ox + 14.5f * u, oy + 10.2f * u, ox + 17.5f * u, oy + 13.8f * u, pFill);
                c.drawRect(ox + 8.5f * u, oy + 15.2f * u, ox + 11.5f * u, oy + 18.8f * u, pFill);
            } else {
                // Exit door + right arrow (Return to Kindle)
                Path door = new Path();
                door.moveTo(ox + 10 * u, oy + 4.5f * u);
                door.lineTo(ox + 4.5f * u, oy + 4.5f * u);
                door.lineTo(ox + 4.5f * u, oy + 19.5f * u);
                door.lineTo(ox + 10 * u, oy + 19.5f * u);
                c.drawPath(door, pStroke);
                c.drawLine(ox + 10 * u, oy + 12 * u, ox + 19.5f * u, oy + 12 * u, pStroke);
                Path tip = new Path();
                tip.moveTo(ox + 15.5f * u, oy + 8 * u);
                tip.lineTo(ox + 19.5f * u, oy + 12 * u);
                tip.lineTo(ox + 15.5f * u, oy + 16 * u);
                c.drawPath(tip, pStroke);
            }
        }
    }

    interface OnItemPickListener {
        void onPick(int index);
    }

    /** 100% Flat Monochrome E-Ink List Dialog (zero Android 3D AlertDialog shadows/bevels). */
    static void showFlatListDialog(final Context act, String title, final String[] items,
                                   int selectedIndex, final OnItemPickListener listener) {
        final Dialog dlg = new Dialog(act, android.R.style.Theme_Translucent_NoTitleBar);
        Window w = dlg.getWindow();
        if (w != null) {
            if (!(act instanceof Activity)) {
                w.setType(WindowManager.LayoutParams.TYPE_SYSTEM_ALERT);
            }
            w.setBackgroundDrawableResource(android.R.color.transparent);
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT);
        }

        DisplayMetrics dm = act.getResources().getDisplayMetrics();
        int cardW = Math.round(dm.widthPixels * 0.86f);
        int maxListH = Math.round(dm.heightPixels * 0.62f);

        FrameLayout backdrop = new FrameLayout(act);
        backdrop.setBackgroundColor(Color.argb(40, 0, 0, 0));
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });

        LinearLayout card = new LinearLayout(act);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.WHITE);
        cardBg.setStroke(dp(act, 2), Color.BLACK);
        cardBg.setCornerRadius(0);
        card.setBackground(cardBg);
        card.setClickable(true);

        // Solid flat black header bar
        LinearLayout hdr = new LinearLayout(act);
        hdr.setOrientation(LinearLayout.HORIZONTAL);
        hdr.setGravity(Gravity.CENTER_VERTICAL);
        hdr.setBackgroundColor(Color.BLACK);
        hdr.setPadding(dp(act, 14), dp(act, 10), dp(act, 10), dp(act, 10));

        TextView tvTitle = new TextView(act);
        tvTitle.setText(title);
        tvTitle.setTextColor(Color.WHITE);
        tvTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        tvTitle.setTypeface(Typeface.DEFAULT_BOLD);
        hdr.addView(tvTitle, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView btnX = new TextView(act);
        btnX.setText("关闭");
        btnX.setTextColor(Color.BLACK);
        btnX.setBackgroundColor(Color.WHITE);
        btnX.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        btnX.setTypeface(Typeface.DEFAULT_BOLD);
        btnX.setPadding(dp(act, 10), dp(act, 4), dp(act, 10), dp(act, 4));
        btnX.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });
        hdr.addView(btnX);
        card.addView(hdr);

        // Flat scrollable list with crisp 1dp black hairlines
        ScrollView sv = new ScrollView(act);
        sv.setVerticalScrollBarEnabled(true);
        LinearLayout listBox = new LinearLayout(act);
        listBox.setOrientation(LinearLayout.VERTICAL);
        for (int i = 0; i < items.length; i++) {
            final int idx = i;
            boolean sel = (i == selectedIndex);
            TextView row = new TextView(act);
            row.setText((sel ? "■  " : "    ") + items[i]);
            row.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
            row.setTypeface(sel ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
            row.setTextColor(sel ? Color.WHITE : Color.BLACK);
            row.setBackgroundColor(sel ? Color.BLACK : Color.WHITE);
            row.setPadding(dp(act, 14), dp(act, 13), dp(act, 14), dp(act, 13));
            row.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) {
                    dlg.dismiss();
                    if (listener != null) listener.onPick(idx);
                }
            });
            listBox.addView(row, new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
            if (i < items.length - 1) {
                View sep = new View(act);
                sep.setBackgroundColor(Color.BLACK);
                listBox.addView(sep, new LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT, Math.max(1, dp(act, 1))));
            }
        }
        sv.addView(listBox);

        // Cap ScrollView height cleanly
        int estH = items.length * dp(act, 48);
        int svH = estH > maxListH ? maxListH : LinearLayout.LayoutParams.WRAP_CONTENT;
        card.addView(sv, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, svH));

        FrameLayout.LayoutParams cp = new FrameLayout.LayoutParams(cardW, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        backdrop.addView(card, cp);
        dlg.setContentView(backdrop);
        dlg.show();
    }

    /** 100% Flat Monochrome E-Ink Confirm / Info Dialog (zero 3D). */
    static void showFlatConfirmDialog(final Context act, String title, String message,
                                      String posText, final Runnable onPos, String negText) {
        final Dialog dlg = new Dialog(act, android.R.style.Theme_Translucent_NoTitleBar);
        Window w = dlg.getWindow();
        if (w != null) {
            if (!(act instanceof Activity)) {
                w.setType(WindowManager.LayoutParams.TYPE_SYSTEM_ALERT);
            }
            w.setBackgroundDrawableResource(android.R.color.transparent);
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT);
        }

        DisplayMetrics dm = act.getResources().getDisplayMetrics();
        int cardW = Math.round(dm.widthPixels * 0.82f);

        FrameLayout backdrop = new FrameLayout(act);
        backdrop.setBackgroundColor(Color.argb(40, 0, 0, 0));
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { dlg.dismiss(); }
        });

        LinearLayout card = new LinearLayout(act);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.WHITE);
        cardBg.setStroke(dp(act, 2), Color.BLACK);
        cardBg.setCornerRadius(0);
        card.setBackground(cardBg);
        card.setClickable(true);

        TextView tvTitle = new TextView(act);
        tvTitle.setText(title);
        tvTitle.setTextColor(Color.WHITE);
        tvTitle.setBackgroundColor(Color.BLACK);
        tvTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        tvTitle.setTypeface(Typeface.DEFAULT_BOLD);
        tvTitle.setPadding(dp(act, 14), dp(act, 10), dp(act, 14), dp(act, 10));
        card.addView(tvTitle);

        TextView tvMsg = new TextView(act);
        tvMsg.setText(message);
        tvMsg.setTextColor(Color.BLACK);
        tvMsg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        tvMsg.setPadding(dp(act, 16), dp(act, 18), dp(act, 16), dp(act, 18));
        card.addView(tvMsg);

        LinearLayout btnRow = new LinearLayout(act);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setPadding(dp(act, 14), 0, dp(act, 14), dp(act, 14));
        if (negText != null) {
            TextView bNeg = makeBtn(act, negText, false);
            bNeg.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) { dlg.dismiss(); }
            });
            LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f);
            nlp.rightMargin = dp(act, 8);
            btnRow.addView(bNeg, nlp);
        }
        if (posText != null) {
            TextView bPos = makeBtn(act, posText, true);
            bPos.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) {
                    dlg.dismiss();
                    if (onPos != null) onPos.run();
                }
            });
            btnRow.addView(bPos, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.0f));
        }
        card.addView(btnRow);

        FrameLayout.LayoutParams cp = new FrameLayout.LayoutParams(cardW, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        backdrop.addView(card, cp);
        dlg.setContentView(backdrop);
        dlg.show();
    }

    /** Shared font picker dialog (reads host-published /dev/kfb/ctl/fonts.list, 100% flat e-ink UI). */
    static void showFontDialog(final Context act, final String currentFont, final Runnable onSaved) {
        final List<String> labels = new ArrayList<String>();
        final List<String> paths = new ArrayList<String>();
        String cur = currentFont != null ? currentFont.trim() : "";
        int selIdx = cur.isEmpty() ? 0 : -1;
        labels.add("系统默认字体");
        paths.add("default");

        List<String> hostFonts = readLines(new File("/dev/kfb/ctl/fonts.list"));
        if (!hostFonts.isEmpty()) {
            List<String> custom = new ArrayList<String>();
            List<String> kindle = new ArrayList<String>();
            for (int i = 0; i < hostFonts.size(); i++) {
                String p = hostFonts.get(i);
                if (p.startsWith("/sdcard/Fonts/")) custom.add(p);
                else if (p.startsWith("/sdcard/KindleFonts/")) kindle.add(p);
            }
            Collections.sort(custom);
            Collections.sort(kindle);
            for (int i = 0; i < custom.size(); i++) {
                String full = custom.get(i);
                String name = full.substring(full.lastIndexOf('/') + 1);
                if (full.equals(cur)) selIdx = labels.size();
                labels.add(stripExt(name));
                paths.add(full);
            }
            for (int i = 0; i < kindle.size(); i++) {
                String full = kindle.get(i);
                String name = full.substring(full.lastIndexOf('/') + 1);
                if (full.equals(cur)) selIdx = labels.size();
                labels.add("[Kindle] " + stripExt(name));
                paths.add(full);
            }
        } else {
            scanFontsDir("/sdcard/Fonts", "", cur, labels, paths);
            scanFontsDir("/sdcard/KindleFonts", "[Kindle] ", cur, labels, paths);
            for (int i = 1; i < paths.size(); i++) {
                if (paths.get(i).equals(cur)) { selIdx = i; break; }
            }
        }

        String title = "全局字体设置（" + Math.max(0, labels.size() - 1) + " 款）";
        showFlatListDialog(act, title, labels.toArray(new String[labels.size()]), selIdx, new OnItemPickListener() {
            @Override
            public void onPick(int which) {
                String chosen = paths.get(which);
                KfbBridge.applySetting("SYSTEM_FONT", chosen);
                if (onSaved != null) onSaved.run();
                showFlatConfirmDialog(
                        act,
                        "字体已保存",
                        "已选择：" + labels.get(which) + "\n\n是否立即重启 kinadriod 使新字体生效？",
                        "立即重启",
                        new Runnable() {
                            @Override public void run() {
                                KfbBridge.sendCmd("restart");
                                if (act instanceof Activity) ((Activity) act).finish();
                            }
                        },
                        "稍后"
                );
            }
        });
    }

    private static void scanFontsDir(String dirPath, String prefix, String cur,
                                     List<String> labels, List<String> paths) {
        File dir = new File(dirPath);
        File[] files = dir.listFiles();
        if (files == null) return;
        Arrays.sort(files);
        for (int i = 0; i < files.length; i++) {
            File f = files[i];
            if (!f.isFile()) continue;
            String n = f.getName();
            String lo = n.toLowerCase(Locale.US);
            if (lo.endsWith(".ttf") || lo.endsWith(".otf") || lo.endsWith(".ttc")) {
                String full = dirPath + "/" + n;
                labels.add(prefix + stripExt(n));
                paths.add(full);
            }
        }
    }

    /** Shared wallpaper settings dialog (sleep screensaver + desktop background, 100% flat e-ink UI). */
    static void showWallpaperDialog(final Context act, final String curMode, final boolean curTrans,
                                    final String curOne, final Runnable onSaved) {
        final List<String> imgs = listWallpapers();
        final String curBg = KfbBridge.getHomeBg(KfbBridge.readSettings());
        int selIdx = "one".equals(curMode) ? 1 : ("kindle".equals(curMode) ? 2 : 0);
        final String[] items = new String[] {
            "休眠壁纸：轮换（PNG自动透出底色）",
            "休眠壁纸：固定单张" + (curOne != null && !curOne.isEmpty() ? "（" + stripExt(curOne) + "）" : "..."),
            "休眠壁纸：Kindle 原生休眠壁纸",
            "桌面背景图片（" + (curBg.isEmpty() ? "无图" : stripExt(curBg)) + "）"
        };
        showFlatListDialog(act, "壁纸与桌面背景（" + imgs.size() + " 张）", items, selIdx, new OnItemPickListener() {
            @Override
            public void onPick(int which) {
                if (which == 0) {
                    KfbBridge.applySettings("SAVER_MODE", "rotate", "KFB_SAVER_TRANS", "1", "SAVER_ONE", "default");
                    if (onSaved != null) onSaved.run();
                } else if (which == 1) {
                    showSingleWallpaperPicker(act, imgs, curOne, onSaved);
                } else if (which == 2) {
                    KfbBridge.applySettings("SAVER_MODE", "kindle", "KFB_SAVER_TRANS", "0");
                    if (onSaved != null) onSaved.run();
                } else if (which == 3) {
                    showHomeBgPicker(act, onSaved);
                }
            }
        });
    }

    static void showHomeBgPicker(final Context act, final Runnable onSaved) {
        final List<String> imgs = listWallpapers();
        final String curBg = KfbBridge.getHomeBg(KfbBridge.readSettings());
        String[] labels = new String[imgs.size() + 1];
        labels[0] = "无背景图（纯白极简报刊底色）";
        int selIdx = curBg.isEmpty() ? 0 : -1;
        for (int i = 0; i < imgs.size(); i++) {
            String fn = imgs.get(i);
            if (fn.equals(curBg)) selIdx = i + 1;
            labels[i + 1] = stripExt(fn);
        }
        String title = imgs.isEmpty()
                ? "桌面背景（请将图片放入 kinadriod/screensaver/）"
                : "选择桌面背景图片（" + imgs.size() + " 张）";
        showFlatListDialog(act, title, labels, selIdx, new OnItemPickListener() {
            @Override
            public void onPick(int which) {
                if (which == 0) {
                    KfbBridge.applySetting("HOME_BG", "default");
                } else {
                    KfbBridge.applySetting("HOME_BG", imgs.get(which - 1));
                }
                KioskActivity.notifyHomeChanged();
                if (onSaved != null) onSaved.run();
            }
        });
    }

    private static void showSingleWallpaperPicker(final Context act, final List<String> imgs,
                                                  final String curOne, final Runnable onSaved) {
        if (imgs.isEmpty()) {
            showFlatConfirmDialog(act, "未找到自定义壁纸",
                    "请将 PNG/JPG 壁纸放入 Kindle 根目录的 kinadriod/screensaver/ 文件夹。",
                    "知道了", null, null);
            return;
        }
        String[] labels = new String[imgs.size()];
        int selIdx = -1;
        for (int i = 0; i < imgs.size(); i++) {
            String fn = imgs.get(i);
            if (fn.equals(curOne)) selIdx = i;
            boolean isPng = fn.toLowerCase(Locale.US).endsWith(".png");
            labels[i] = stripExt(fn) + (isPng ? " [透明PNG]" : " [JPG]");
        }
        showFlatListDialog(act, "选择固定壁纸（PNG自动透底）", labels, selIdx, new OnItemPickListener() {
            @Override
            public void onPick(int which) {
                String chosen = imgs.get(which);
                KfbBridge.applySettings("SAVER_MODE", "one", "SAVER_ONE", chosen, "KFB_SAVER_TRANS", "1");
                if (onSaved != null) onSaved.run();
            }
        });
    }

    static List<String> listWallpapers() {
        List<String> hostList = readLines(new File("/dev/kfb/ctl/savers.list"));
        if (!hostList.isEmpty()) {
            Collections.sort(hostList);
            return hostList;
        }
        List<String> out = new ArrayList<String>();
        File dir = new File("/dev/vdsavers");
        if (!dir.isDirectory()) dir = new File("/sdcard/Screensaver");
        File[] files = dir.listFiles();
        if (files == null) return out;
        Arrays.sort(files);
        for (int i = 0; i < files.length; i++) {
            File f = files[i];
            if (!f.isFile()) continue;
            String n = f.getName();
            String lo = n.toLowerCase(Locale.US);
            if ("default.png".equals(lo)) continue;
            if (lo.endsWith(".png") || lo.endsWith(".jpg") || lo.endsWith(".jpeg") || lo.endsWith(".bmp")) {
                out.add(n);
            }
        }
        return out;
    }

    private static List<String> readLines(File f) {
        List<String> out = new ArrayList<String>();
        if (!f.isFile() || !f.canRead()) return out;
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(f), StandardCharsets.UTF_8));
            String line;
            while ((line = br.readLine()) != null) {
                String s = line.trim();
                if (!s.isEmpty() && !out.contains(s)) out.add(s);
            }
        } catch (Throwable ignored) {
        } finally {
            if (br != null) { try { br.close(); } catch (Throwable ignored) {} }
        }
        return out;
    }

    private static String stripExt(String name) {
        if (name == null) return "";
        int dot = name.lastIndexOf('.');
        return dot > 0 ? name.substring(0, dot) : name;
    }
}
