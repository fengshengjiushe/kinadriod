package com.veradroid.mini;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.BatteryManager;
import android.os.Process;
import android.util.Log;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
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
    private static final File WEREAD_BOOKS_FILE = new File(CTL_DIR, "weread.books");
    private static final File COVERS_DIR = new File(KFB_DIR, "covers");
    private static final File CMD_FIFO = new File(CTL_DIR, "cmd");

    static final String PKG_WEREAD = "com.tencent.weread.eink";
    static final String PKG_EINKBRO = "info.plateaukao.einkbro";
    static final String PKG_VERAIME = "com.veradroid.ime";
    static final String DEFAULT_HOME_CARDS = "recentonly:1:0,motto:1:0,stats:1:0,clock:1:1,apps:0:1,timeonly:0:1";
    static final String[] ALL_CARD_IDS = new String[] {
        "recentonly", "motto", "stats", "clock", "apps", "timeonly"
    };

    static final class CardCfg {
        String id;
        boolean visible;
        boolean solid;

        CardCfg(String id, boolean visible, boolean solid) {
            this.id = id;
            this.visible = visible;
            this.solid = solid;
        }
    }

    private static final ExecutorService SENDER = Executors.newSingleThreadExecutor(new ThreadFactory() {
        @Override
        public Thread newThread(Runnable r) {
            Thread t = new Thread(r, "kfb-sender");
            t.setDaemon(true);
            return t;
        }
    });

    private KfbBridge() {}

    static final class WeReadBook {
        int slot;
        String bookId;
        String title;
        boolean hasCover;

        WeReadBook(int slot, String bookId, String title, boolean hasCover) {
            this.slot = slot;
            this.bookId = bookId;
            this.title = title;
            this.hasCover = hasCover;
        }
    }

    static List<WeReadBook> readWeReadBooks() {
        List<WeReadBook> out = new ArrayList<WeReadBook>();
        if (!WEREAD_BOOKS_FILE.isFile() || !WEREAD_BOOKS_FILE.canRead()) return out;
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(WEREAD_BOOKS_FILE), StandardCharsets.UTF_8));
            String line;
            while ((line = br.readLine()) != null) {
                line = line.trim();
                if (line.isEmpty()) continue;
                String[] parts = line.split("\\|", -1);
                if (parts.length < 4) continue;
                int slot = parseInt(parts[0], -1);
                if (slot < 0 || slot >= 5) continue;
                String bid = parts[1].trim();
                String title = parts[2].trim();
                boolean has = "1".equals(parts[3].trim());
                out.add(new WeReadBook(slot, bid, title, has));
            }
        } catch (Throwable ignored) {
        } finally {
            if (br != null) { try { br.close(); } catch (Throwable ignored) {} }
        }
        return out;
    }

    static File getWeReadCoverFile(int slot) {
        if (slot < 0 || slot >= 5) return null;
        File f = new File(COVERS_DIR, slot + ".img");
        return (f.isFile() && f.canRead() && f.length() >= 512) ? f : null;
    }

    static String getWeReadBooksSig() {
        if (!WEREAD_BOOKS_FILE.isFile()) return "";
        StringBuilder sb = new StringBuilder();
        sb.append(WEREAD_BOOKS_FILE.lastModified()).append(':').append(WEREAD_BOOKS_FILE.length());
        for (int i = 0; i < 5; i++) {
            File cf = new File(COVERS_DIR, i + ".img");
            if (cf.isFile()) {
                sb.append('|').append(i).append(':').append(cf.lastModified()).append(':').append(cf.length());
            }
        }
        return sb.toString();
    }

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

    static String getHomeBg(Map<String, String> settings) {
        if (settings == null) return "";
        String v = settings.get("HOME_BG");
        if (v == null) return "";
        v = v.trim();
        return ("default".equals(v) || "none".equals(v)) ? "" : v;
    }

    static int getHomeBgAlpha(Map<String, String> settings) {
        int a = parseInt(settings != null ? settings.get("HOME_BG_ALPHA") : null, 30);
        return Math.max(0, Math.min(100, a));
    }

    static int getHomeCardRadius(Map<String, String> settings) {
        int r = parseInt(settings != null ? settings.get("HOME_CARD_RADIUS") : null, 10);
        return Math.max(0, Math.min(24, r));
    }

    static boolean getHomeCardBorder(Map<String, String> settings) {
        if (settings == null) return true;
        return !"0".equals(settings.get("HOME_CARD_BORDER"));
    }

    static int getHomeCardAlpha(Map<String, String> settings) {
        int a = parseInt(settings != null ? settings.get("HOME_CARD_ALPHA") : null, 100);
        return Math.max(0, Math.min(100, a));
    }

    static String getHomeMotto(Map<String, String> settings) {
        if (settings == null) return "";
        String v = settings.get("HOME_MOTTO");
        if (v == null) return "";
        v = v.trim();
        return ("default".equals(v) || "none".equals(v)) ? "" : v;
    }

    static String cardLabel(String id) {
        if ("recentonly".equals(id)) return "单独最近阅读（叠放书架）";
        if ("apps".equals(id)) return "最近打开 + 全部应用";
        if ("stats".equals(id)) return "阅读时长统计";
        if ("clock".equals(id)) return "当前时间与月历";
        if ("timeonly".equals(id)) return "单独居中时间（无日历）";
        if ("motto".equals(id)) return "每日格言 / 随机诗句";
        return id;
    }

    static List<CardCfg> parseHomeCards(Map<String, String> settings) {
        String raw = settings != null ? settings.get("HOME_CARDS") : null;
        if (raw == null || raw.trim().isEmpty() || "default".equals(raw.trim())) {
            raw = DEFAULT_HOME_CARDS;
        }
        List<CardCfg> out = new ArrayList<CardCfg>();
        String[] parts = raw.trim().split(",");
        for (int i = 0; i < parts.length; i++) {
            String p = parts[i].trim();
            if (p.isEmpty()) continue;
            String[] seg = p.split(":");
            String id = seg[0].trim();
            if (!isKnownCard(id) || containsCard(out, id)) continue;
            boolean vis = seg.length < 2 || !"0".equals(seg[1].trim());
            boolean solid = seg.length < 3 || !"0".equals(seg[2].trim());
            out.add(new CardCfg(id, vis, solid));
        }
        for (int i = 0; i < ALL_CARD_IDS.length; i++) {
            String id = ALL_CARD_IDS[i];
            if (!containsCard(out, id)) {
                boolean defVis = "recentonly".equals(id) || "motto".equals(id)
                        || "stats".equals(id) || "clock".equals(id);
                boolean defSolid = "clock".equals(id) || "apps".equals(id) || "timeonly".equals(id);
                out.add(new CardCfg(id, defVis, defSolid));
            }
        }
        return out;
    }

    static String encodeHomeCards(List<CardCfg> cards) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < cards.size(); i++) {
            CardCfg c = cards.get(i);
            if (i > 0) sb.append(',');
            sb.append(c.id).append(':').append(c.visible ? '1' : '0').append(':').append(c.solid ? '1' : '0');
        }
        return sb.toString();
    }

    private static boolean isKnownCard(String id) {
        for (int i = 0; i < ALL_CARD_IDS.length; i++) {
            if (ALL_CARD_IDS[i].equals(id)) return true;
        }
        return false;
    }

    private static boolean containsCard(List<CardCfg> list, String id) {
        for (int i = 0; i < list.size(); i++) {
            if (list.get(i).id.equals(id)) return true;
        }
        return false;
    }

    static String getLastReadPkg(Context ctx, Map<String, String> settings) {
        List<String> apps = getInstalledUserApps(ctx);
        if (settings != null) {
            String[] keys = new String[] { "LAST_READ_PKG", "ACTIVE_APP", "APP_1", "SINGLE_APP" };
            for (int i = 0; i < keys.length; i++) {
                String p = settings.get(keys[i]);
                if (p != null) {
                    p = p.trim();
                    if (!p.isEmpty() && !PKG_VERAIME.equals(p) && !"com.veradroid.mini".equals(p) && apps.contains(p)) {
                        return p;
                    }
                }
            }
        }
        for (int i = 0; i < apps.size(); i++) {
            if (!PKG_VERAIME.equals(apps.get(i))) return apps.get(i);
        }
        return apps.isEmpty() ? "" : apps.get(0);
    }

    static File resolveWallpaperFile(String filename) {
        if (filename == null || filename.trim().isEmpty()) return null;
        String fn = filename.trim();
        if (fn.indexOf('/') >= 0 || fn.indexOf('\\') >= 0 || fn.contains("..")) return null;
        File[] dirs = new File[] {
            new File("/dev/vdsavers"),
            new File("/sdcard/Screensaver"),
            new File("/data/media/0/Screensaver"),
            new File("/storage/emulated/0/Screensaver")
        };
        for (int i = 0; i < dirs.length; i++) {
            File f = new File(dirs[i], fn);
            if (f.isFile() && f.canRead() && f.length() > 64) return f;
        }
        return null;
    }

    static Bitmap decodeSampledBitmap(File f, int reqW, int reqH) {
        if (f == null || !f.isFile() || !f.canRead()) return null;
        try {
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(f.getAbsolutePath(), opts);
            if (opts.outWidth <= 0 || opts.outHeight <= 0) return null;
            int inSample = 1;
            int w = opts.outWidth;
            int h = opts.outHeight;
            while (w / (inSample * 2) >= reqW && h / (inSample * 2) >= reqH) {
                inSample *= 2;
            }
            opts.inJustDecodeBounds = false;
            opts.inSampleSize = inSample;
            opts.inPreferredConfig = Bitmap.Config.RGB_565;
            return BitmapFactory.decodeFile(f.getAbsolutePath(), opts);
        } catch (Throwable ignored) {
            return null;
        }
    }

    static File getLastPreviewFile(Context ctx) {
        if (ctx == null) return null;
        return new File(ctx.getFilesDir(), "last_preview.png");
    }

    static Bitmap loadLastPreviewBitmap(Context ctx) {
        File f = getLastPreviewFile(ctx);
        if (f == null || !f.isFile() || f.length() < 128) return null;
        return decodeSampledBitmap(f, 240, 320);
    }

    /**
     * Consume host-captured raw framebuffer snapshot (/dev/kfb/home/last_fb.raw) if present,
     * OR directly subsample the live framebuffer when returning from a reading app (~15ms, 0% idle cost).
     */
    static boolean consumePendingFbSnapshot(Context ctx) {
        if (ctx == null) return false;
        File raw = new File(HOME_DIR, "last_fb.raw");
        File meta = new File(HOME_DIR, "last_fb.meta");
        if (!raw.isFile() || raw.length() < 4096) return false;
        Map<String, String> m = readKv(meta);
        String fmt = m.get("fmt");
        boolean ok = subsampleFbToPreview(ctx, raw, "y8".equals(fmt));
        try { raw.delete(); } catch (Throwable ignored) {}
        try { meta.delete(); } catch (Throwable ignored) {}
        return ok;
    }

    static boolean captureLiveReadingPreview(Context ctx) {
        if (ctx == null) return false;
        String fg = readFirstLine(FG_FILE);
        if (fg.isEmpty() || "com.veradroid.mini".equals(fg) || PKG_VERAIME.equals(fg)) return false;
        File y8Flag = new File(KFB_DIR, "y8");
        File fbY8 = new File(KFB_DIR, "fb.y8");
        if (y8Flag.exists() && fbY8.isFile() && fbY8.canRead() && fbY8.length() > 4096) {
            return subsampleFbToPreview(ctx, fbY8, true);
        }
        String pg = readFirstLine(new File(KFB_DIR, "page"));
        File fb = "1".equals(pg) ? new File(KFB_DIR, "fb2") : new File(KFB_DIR, "fb");
        if (!fb.isFile() || !fb.canRead() || fb.length() < 4096) {
            fb = new File(KFB_DIR, "fb");
        }
        if (!fb.isFile() || !fb.canRead() || fb.length() < 4096) return false;
        return subsampleFbToPreview(ctx, fb, false);
    }

    private static boolean subsampleFbToPreview(Context ctx, File rawFile, boolean forceY8) {
        int[] dims = readFbDims();
        int fbW = dims[0];
        int fbH = dims[1];
        if (fbW < 200 || fbH < 200) return false;
        long len = rawFile.length();
        int bpp;
        if (forceY8 || len < (long) fbW * fbH * 2L) {
            bpp = 1;
        } else if (len >= (long) fbW * fbH * 4L) {
            bpp = 4;
        } else {
            bpp = 2;
        }
        if (len < (long) fbW * fbH * bpp) return false;

        int dstW = 210;
        int dstH = Math.max(240, Math.min(320, Math.round(dstW * ((float) fbH / (float) fbW))));
        int[] pixels = new int[dstW * dstH];
        byte[] rowBuf = new byte[fbW * bpp];
        RandomAccessFile raf = null;
        try {
            raf = new RandomAccessFile(rawFile, "r");
            long lumSum = 0;
            for (int dy = 0; dy < dstH; dy++) {
                int sy = (int) ((long) dy * fbH / dstH);
                raf.seek((long) sy * fbW * bpp);
                raf.readFully(rowBuf);
                int rowOff = dy * dstW;
                for (int dx = 0; dx < dstW; dx++) {
                    int sx = (int) ((long) dx * fbW / dstW);
                    int r, g, b;
                    if (bpp == 1) {
                        int y = rowBuf[sx] & 0xFF;
                        r = y; g = y; b = y;
                    } else if (bpp == 2) {
                        int idx = sx * 2;
                        int v = (rowBuf[idx] & 0xFF) | ((rowBuf[idx + 1] & 0xFF) << 8);
                        r = ((v >> 11) & 0x1F) * 255 / 31;
                        g = ((v >> 5) & 0x3F) * 255 / 63;
                        b = (v & 0x1F) * 255 / 31;
                    } else {
                        int idx = sx * 4;
                        r = rowBuf[idx] & 0xFF;
                        g = rowBuf[idx + 1] & 0xFF;
                        b = rowBuf[idx + 2] & 0xFF;
                    }
                    lumSum += (r + g + b) / 3;
                    pixels[rowOff + dx] = 0xFF000000 | (r << 16) | (g << 8) | b;
                }
            }
            // Skip writing if buffer is almost solid black (uninitialized/sleeping)
            if (lumSum / (dstW * dstH) < 12) return false;

            Bitmap bmp = Bitmap.createBitmap(pixels, dstW, dstH, Bitmap.Config.RGB_565);
            File out = getLastPreviewFile(ctx);
            File tmp = new File(ctx.getFilesDir(), "last_preview.png.tmp");
            FileOutputStream fos = null;
            try {
                fos = new FileOutputStream(tmp);
                bmp.compress(Bitmap.CompressFormat.PNG, 90, fos);
                fos.flush();
            } finally {
                if (fos != null) { try { fos.close(); } catch (Throwable ignored) {} }
                bmp.recycle();
            }
            if (out != null && tmp.renameTo(out)) {
                return true;
            }
            tmp.delete();
            return false;
        } catch (Throwable e) {
            Log.w(TAG, "subsampleFbToPreview failed: " + e);
            return false;
        } finally {
            if (raf != null) { try { raf.close(); } catch (Throwable ignored) {} }
        }
    }

    private static int[] readFbDims() {
        String line = readFirstLine(new File(KFB_DIR, "info"));
        if (!line.isEmpty()) {
            String[] parts = line.split("\\s+");
            if (parts.length >= 2) {
                int w = parseInt(parts[0], 0);
                int h = parseInt(parts[1], 0);
                if (w > 0 && h > 0) return new int[] { w, h };
            }
        }
        return new int[] { 1072, 1448 };
    }

    private static String readFirstLine(File f) {
        if (f == null || !f.isFile() || !f.canRead()) return "";
        BufferedReader br = null;
        try {
            br = new BufferedReader(new InputStreamReader(new FileInputStream(f), StandardCharsets.UTF_8));
            String s = br.readLine();
            return s != null ? s.trim() : "";
        } catch (Throwable ignored) {
            return "";
        } finally {
            if (br != null) { try { br.close(); } catch (Throwable ignored) {} }
        }
    }

    static String formatReadDuration(long sec) {
        if (sec < 30L) return "0 分钟";
        if (sec < 3600L) {
            long m = Math.max(1L, Math.round(sec / 60.0));
            return m + " 分钟";
        }
        double h = sec / 3600.0;
        return String.format(Locale.US, "%.1f 小时", h);
    }

    static int parseInt(String s, int def) {
        if (s == null) return def;
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }

    static long parseLong(String s, long def) {
        if (s == null) return def;
        try { return Long.parseLong(s.trim()); } catch (Exception e) { return def; }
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
