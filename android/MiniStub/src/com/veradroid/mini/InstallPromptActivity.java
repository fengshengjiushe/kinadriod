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
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.util.List;

/** Minimal prompt shown only when 0 user apps are installed yet. */
public class InstallPromptActivity extends Activity {
    private static final long POLL_MS = 2500L;
    private static final File INSTALLING_FLAG = new File("/dev/kfb/ctl/installing.apk");
    private static final File STAGING_APK = new File("/data/local/tmp/vdinst.apk");

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private TextView mTitle;
    private TextView mBody;

    private final Runnable mPoll = new Runnable() {
        @Override
        public void run() {
            if (!isFinishing() && !checkAndLaunch()) {
                mHandler.postDelayed(this, POLL_MS);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER);
        root.setBackgroundColor(Color.WHITE);
        int pad = dp(28);
        root.setPadding(pad, pad, pad, pad);

        mTitle = new TextView(this);
        mTitle.setTextColor(Color.BLACK);
        mTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        mTitle.setTypeface(Typeface.DEFAULT_BOLD);
        mTitle.setGravity(Gravity.CENTER);
        root.addView(mTitle);

        mBody = new TextView(this);
        mBody.setTextColor(Color.BLACK);
        mBody.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        mBody.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        bp.topMargin = dp(18);
        root.addView(mBody, bp);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        rp.topMargin = dp(26);

        TextView btnScan = makeBtn("扫描并安装 APK", true);
        btnScan.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                KfbBridge.sendCmd("scanapks");
                checkAndLaunch();
            }
        });
        row.addView(btnScan);

        TextView btnExit = makeBtn("返回 Kindle", false);
        LinearLayout.LayoutParams ep = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        ep.leftMargin = dp(14);
        btnExit.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                KfbBridge.sendCmd("exit");
                finish();
            }
        });
        row.addView(btnExit, ep);

        root.addView(row, rp);
        setContentView(root);
        checkAndLaunch();
    }

    @Override
    protected void onResume() {
        super.onResume();
        mHandler.removeCallbacks(mPoll);
        if (!checkAndLaunch()) mHandler.postDelayed(mPoll, POLL_MS);
    }

    @Override
    protected void onPause() {
        mHandler.removeCallbacks(mPoll);
        super.onPause();
    }

    private boolean checkAndLaunch() {
        List<String> apps = KfbBridge.getInstalledUserApps(this);
        if (!apps.isEmpty()) {
            String pkg = apps.get(0);
            try {
                Intent launch = getPackageManager().getLaunchIntentForPackage(pkg);
                if (launch != null) {
                    launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION);
                    startActivity(launch);
                    overridePendingTransition(0, 0);
                    finish();
                    return true;
                }
            } catch (Exception ignored) {}
        }
        boolean busy = INSTALLING_FLAG.exists() || STAGING_APK.exists();
        if (busy) {
            mTitle.setText("正在安装应用...");
            mBody.setText("检测到安装包，正在以极速模式安装（约 15–30 秒），完成后将自动打开。");
        } else {
            mTitle.setText("尚未安装安卓应用");
            mBody.setText("请用数据线将最多 2 个 32 位 ARM (.apk) 软件（合计约 150MB 以内）放入 Kindle 根目录的\nveradroid-mini-apks\n文件夹后重新启动本系统即可自动安装。");
        }
        return false;
    }

    private TextView makeBtn(String label, boolean primary) {
        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        tv.setTypeface(Typeface.DEFAULT_BOLD);
        tv.setTextColor(primary ? Color.WHITE : Color.BLACK);
        tv.setPadding(dp(18), dp(10), dp(18), dp(10));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(primary ? Color.BLACK : Color.WHITE);
        bg.setStroke(dp(2), Color.BLACK);
        bg.setCornerRadius(0);
        tv.setBackground(bg);
        return tv;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
