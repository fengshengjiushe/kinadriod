package com.veradroid.mini;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.BatteryManager;
import android.os.Process;
import android.util.Log;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ThreadFactory;

final class KfbBridge {
    private static final String TAG = "KfbBridge";
    private static final File KFB_DIR = new File("/dev/kfb");
    private static final File HOME_DIR = new File(KFB_DIR, "home");
    private static final File CTL_DIR = new File(KFB_DIR, "ctl");
    private static final File FG_FILE = new File(KFB_DIR, "fg");
    private static final File SETTINGS_FILE = new File(KFB_DIR, "settings");
    private static final File STATUS_FILE = new File(CTL_DIR, "status");
    private static final File OTA_STATE_FILE = new File(CTL_DIR, "ota.state");
    private static final File OP_STATE_FILE = new File(CTL_DIR, "op.state");
    private static final File CMD_FIFO = new File(CTL_DIR, "cmd");

    static final String PKG_WEREAD = "com.tencent.weread.eink";
    static final String PKG_EINKBRO = "info.plateaukao.einkbro";
    static final String PKG_VERAIME = "com.veradroid.ime";

    private static final ExecutorService SENDER = Executors.newSingleThreadExecutor(new ThreadFactory() {
        @Override
        public Thread newThread(Runnable r) {
            Thread t = new Thread(r, "kfb-sender");
            t.setDaemon(true);
            return t;
        }
    });

    private KfbBridge() {}

    static Map<String, String> readSettings() {
        return readKv(SETTINGS_FILE);
    }

    static Map<String, String> readOtaState() {
        return readKv(OTA_STATE_FILE);
    }

    static Map<String, String> readOpState() {
        return readKv(OP_STATE_FILE);
    }

    static String getHomeTitle(Map<String, String> settings) {
        if (settings != null) {
            String t = settings.get("HOME_TITLE");
            if (t != null) {
                t = t.trim();
                if (!t.isEmpty() && !"default".equals(t) && !"none".equals(t)) {
                    return t;
                }
            }
        }
        return "kinadriod";
    }

    static Map<String, String> readStatus(Context ctx) {
        Map<String, String> st = readKv(STATUS_FILE);
        if (ctx != null && !st.containsKey("battery")) {
            try {
                Intent b = ctx.getApplicationContext().registerReceiver(
                        null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
                if (b != null) {
                    int lv = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
                    int sc = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
                    if (lv >= 0 && sc > 0) {
                        st.put("battery", String.valueOf(Math.min(100, lv * 100 / sc)));
                    }
                }
            } catch (Throwable ignored) {}
        }
        return st;
    }

    static String getActiveApp(Map<String, String> settings) {
        String pkg = settings.get("ACTIVE_APP");
        if (pkg == null || pkg.trim().isEmpty()) pkg = settings.get("APP_1");
        if (pkg == null || pkg.trim().isEmpty()) pkg = settings.get("SINGLE_APP");
        if (pkg == null) return "";
        pkg = pkg.trim();
        return ("none".equals(pkg) || "default".equals(pkg)) ? "" : pkg;
    }

    /**
     * Discover all installed third-party user APKs (including WeRead, EinkBro, VeraIME, etc.).
     * Sorted deterministically: WeRead -> EinkBro -> VeraIME -> others alphabetically.
     */
    static List<String> getInstalledUserApps(Context ctx) {
        List<String> out = new ArrayList<String>();
        if (ctx != null) {
            try {
                PackageManager pm = ctx.getPackageManager();
                List<ApplicationInfo> apps = pm.getInstalledApplications(0);
                for (int i = 0; i < apps.size(); i++) {
                    ApplicationInfo ai = apps.get(i);
                    if ((ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0) continue;
                    String p = ai.packageName;
                    if (p == null || p.isEmpty() || p.equals("com.veradroid.mini")) continue;
                    if (!out.contains(p)) out.add(p);
                }
            } catch (Throwable ignored) {}
        }
        Collections.sort(out, new Comparator<String>() {
            @Override
            public int compare(String a, String b) {
                int ra = rankPkg(a);
                int rb = rankPkg(b);
                if (ra != rb) return ra - rb;
                return a.compareTo(b);
            }
        });
        return out;
    }

    private static int rankPkg(String pkg) {
        if (PKG_WEREAD.equals(pkg)) return 0;
        if (PKG_EINKBRO.equals(pkg)) return 1;
        if (PKG_VERAIME.equals(pkg)) return 2;
        return 10;
    }

    static int iconKindFor(String pkg) {
        if (PKG_WEREAD.equals(pkg)) return FlatUi.FlatIconView.KIND_BOOK;
        if (PKG_EINKBRO.equals(pkg)) return FlatUi.FlatIconView.KIND_GLOBE;
        if (PKG_VERAIME.equals(pkg)) return FlatUi.FlatIconView.KIND_KEYBOARD;
        return FlatUi.FlatIconView.KIND_APP;
    }

    static String subtitleFor(String pkg) {
        if (PKG_WEREAD.equals(pkg)) return "电子书阅读";
        if (PKG_EINKBRO.equals(pkg)) return "墨水屏浏览";
        if (PKG_VERAIME.equals(pkg)) return "轻量输入法";
        return "已安装应用";
    }

    static String getAppLabel(Context ctx, String pkg) {
        if (PKG_WEREAD.equals(pkg)) return "微信读书";
        if (PKG_EINKBRO.equals(pkg)) return "EinkBro";
        if (PKG_VERAIME.equals(pkg)) return "VeraIME";
        if (ctx == null || pkg == null || pkg.isEmpty()) return pkg;
        try {
            PackageManager pm = ctx.getPackageManager();
            ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
            CharSequence cs = pm.getApplicationLabel(ai);
            if (cs != null && cs.length() > 0) return cs.toString();
        } catch (Throwable ignored) {}
        int dot = pkg.lastIndexOf('.');
        return dot >= 0 && dot + 1 < pkg.length() ? pkg.substring(dot + 1) : pkg;
    }

    static void writeFg(final String pkg) {
        SENDER.execute(new Runnable() {
            @Override
            public void run() {
                FileOutputStream fos = null;
                try {
                    fos = new FileOutputStream(FG_FILE);
                    fos.write(((pkg != null ? pkg : "") + "\n").getBytes(StandardCharsets.UTF_8));
                    fos.flush();
                } catch (Throwable ignored) {
                } finally {
                    if (fos != null) { try { fos.close(); } catch (Throwable ignored) {} }
                }
            }
        });
    }

    static void sendCmd(final String cmd) {
        if (cmd == null || cmd.trim().isEmpty()) return;
        SENDER.execute(new Runnable() {
            @Override
            public void run() {
                writeCmd(cmd.trim());
            }
        });
    }

    static void applySetting(final String key, final String value) {
        applySettings(key, value);
    }

    static void applySettings(final String... kvPairs) {
        if (kvPairs == null || kvPairs.length < 2) return;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i + 1 < kvPairs.length; i += 2) {
            if (kvPairs[i] != null && kvPairs[i + 1] != null) {
                sb.append(kvPairs[i]).append('=').append(kvPairs[i + 1]).append('\n');
            }
        }
        final String payload = sb.toString();
        if (payload.isEmpty()) return;
        SENDER.execute(new Runnable() {
            @Override
            public void run() {
                File target = (HOME_DIR.isDirectory() && HOME_DIR.canWrite())
                        ? new File(HOME_DIR, "settings.new")
                        : new File(CTL_DIR, "settings.new");
                if (writeAtomic(target, payload.getBytes(StandardCharsets.UTF_8))) {
                    writeCmd("apply");
                }
            }
        });
    }

    private static boolean writeAtomic(File target, byte[] data) {
        File parent = target.getParentFile();
        if (parent == null) return false;
        File tmp = new File(parent, target.getName() + ".tmp." + Process.myPid());
        FileOutputStream fos = null;
        try {
            fos = new FileOutputStream(tmp);
            fos.write(data);
            fos.flush();
        } catch (Throwable e) {
            Log.w(TAG, "writeAtomic failed: " + e);
            tmp.delete();
            return false;
        } finally {
            if (fos != null) { try { fos.close(); } catch (Throwable ignored) {} }
        }
        if (!tmp.renameTo(target)) {
            tmp.delete();
            return false;
        }
        return true;
    }

    private static void writeCmd(String line) {
        FileOutputStream fos = null;
        try {
            fos = new FileOutputStream(CMD_FIFO);
            fos.write((line + "\n").getBytes(StandardCharsets.UTF_8));
            fos.flush();
        } catch (Throwable t) {
            Log.w(TAG, "writeCmd(" + line + ") failed: " + t);
        } finally {
            if (fos != null) { try { fos.close(); } catch (Throwable ignored) {} }
        }
    }

    private static Map<String, String> readKv(File file) {
        Map<String, String> map = new HashMap<String, String>();
        if (!file.isFile() || !file.canRead()) return map;
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(file), StandardCharsets.UTF_8));
            String line;
            while ((line = br.readLine()) != null) {
                int eq = line.indexOf('=');
                if (eq <= 0) continue;
                String k = line.substring(0, eq).trim();
                String v = line.substring(eq + 1).trim();
                if (!k.isEmpty()) map.put(k, v);
            }
        } catch (Exception ignored) {
        } finally {
            if (br != null) { try { br.close(); } catch (Exception ignored) {} }
        }
        return map;
    }
}
