package husk;

import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.XmlBlock;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import org.xmlpull.v1.XmlPullParser;

/** Other translation-layer APKs next to this one (Documents/TranslationLayer/<id>/package.txt), as PackageManager lists them. */
public final class GuestPackages {
    private GuestPackages() {}
    private static final String NS = "http://schemas.android.com/apk/res/android";
    private static final String[] DATA_FOLDERS = {
        "java-data", "unity-data", "cocos-data", "minecraft-data", "sdl-data",
        "ue4-data", "gta-data", "na-data", "godot-data", "flutter-data", "gm-data"
    };

    public static final class App {
        public final String pkg, apk, dir, label, versionName;
        public final int versionCode;
        App(String pkg, String apk, String dir, String label, int versionCode, String versionName) {
            this.pkg = pkg; this.apk = apk; this.dir = dir; this.label = label;
            this.versionCode = versionCode; this.versionName = versionName;
        }
    }

    private static final class Ver {
        final int code;
        final String name;
        Ver(int code, String name) { this.code = code; this.name = name; }
    }

    public static List<App> list() {
        ArrayList<App> out = new ArrayList<>();
        File root = null;
        for (File d = new File(Native.dataDir()); d != null; d = d.getParentFile()) {
            if (new File(d, "package.txt").isFile()) { root = d.getParentFile(); break; }
        }
        if (root == null || !root.isDirectory()) return out;
        File[] dirs = root.listFiles();
        if (dirs == null) return out;
        for (File d : dirs) {
            if (!d.isDirectory()) continue;
            String pkg = read(new File(d, "package.txt"));
            if (pkg == null || pkg.isEmpty()) continue;
            String apk = pickApk(d);
            if (apk == null) continue;
            String label = read(new File(d, "label.txt"));
            Ver ver = version(apk);
            out.add(new App(pkg, apk, dataDir(d), label != null && !label.isEmpty() ? label : pkg, ver.code, ver.name));
        }
        return out;
    }

    public static App find(String pkg) {
        if (pkg == null) return null;
        for (App a : list()) if (pkg.equals(a.pkg)) return a;
        return null;
    }

    private static String read(File f) {
        try {
            byte[] b = java.nio.file.Files.readAllBytes(f.toPath());
            return new String(b, java.nio.charset.StandardCharsets.UTF_8).trim();
        } catch (Exception e) { return null; }
    }

    /** Prefer base.apk over config/split/asset packs. */
    private static boolean isSplit(String name) {
        String n = name.toLowerCase(java.util.Locale.ROOT);
        if (n.equals("base.apk") || n.equals("base-master.apk")) return false;
        return n.startsWith("config.") || n.startsWith("split_") || n.startsWith("asset_pack")
                || n.startsWith("base-") || n.startsWith("install_time");
    }

    private static String pickApk(File d) {
        File[] files = d.listFiles();
        if (files == null) return null;
        File best = null;
        for (File f : files) {
            String n = f.getName();
            if (n.length() <= 4 || !n.regionMatches(true, n.length() - 4, ".apk", 0, 4)) continue;
            if (best == null) { best = f; continue; }
            boolean split = isSplit(n), bestSplit = isSplit(best.getName());
            if (!split && bestSplit) best = f;
            else if (!split && !bestSplit && (n.equalsIgnoreCase("base.apk") || n.equalsIgnoreCase("base-master.apk"))) best = f;
        }
        return best == null ? null : best.getPath();
    }

    private static String dataDir(File d) {
        for (String n : DATA_FOLDERS) {
            File f = new File(d, n);
            if (f.isDirectory()) return f.getPath();
        }
        return d.getPath();
    }

    private static Ver version(String apk) {
        int code = 1;
        String name = "1.0";
        try (java.util.zip.ZipFile z = new java.util.zip.ZipFile(apk)) {
            java.util.zip.ZipEntry e = z.getEntry("AndroidManifest.xml");
            if (e == null) return new Ver(code, name);
            java.io.ByteArrayOutputStream d = new java.io.ByteArrayOutputStream();
            try (java.io.InputStream in = z.getInputStream(e)) {
                byte[] b = new byte[8192];
                for (int n; (n = in.read(b)) > 0;) d.write(b, 0, n);
            }
            XmlBlock.Parser p = new XmlBlock(d.toByteArray(), "AndroidManifest.xml").newParser();
            int t;
            while ((t = p.next()) != XmlPullParser.END_DOCUMENT) {
                if (t != XmlPullParser.START_TAG || !"manifest".equals(p.getName())) continue;
                code = p.getAttributeIntValue(NS, "versionCode", 1);
                String vn = p.getAttributeValue(NS, "versionName");
                if (vn != null && !vn.isEmpty()) name = vn;
                break;
            }
        } catch (Exception e) {}
        return new Ver(code, name);
    }

    public static ApplicationInfo applicationInfo(App g) {
        ApplicationInfo a = new ApplicationInfo();
        a.packageName = a.processName = g.pkg;
        a.sourceDir = a.publicSourceDir = g.apk;
        a.dataDir = a.deviceProtectedDataDir = g.dir;
        a.enabled = true;
        a.flags = ApplicationInfo.FLAG_HAS_CODE | ApplicationInfo.FLAG_INSTALLED;
        a.nonLocalizedLabel = g.label;
        return a;
    }

    public static PackageInfo packageInfo(App g, int flags) {
        PackageInfo p = new PackageInfo();
        p.packageName = g.pkg;
        p.versionCode = g.versionCode;
        p.versionName = g.versionName != null ? g.versionName : "1.0";
        p.applicationInfo = applicationInfo(g);
        p.firstInstallTime = p.lastUpdateTime = new File(g.apk).lastModified();
        if ((flags & PackageManager.GET_ACTIVITIES) != 0) p.activities = new ActivityInfo[] { launcher(g) };
        return p;
    }

    public static ActivityInfo launcher(App g) {
        ActivityInfo a = new ActivityInfo();
        a.name = g.pkg + ".MainActivity";
        a.packageName = g.pkg;
        a.exported = true;
        a.enabled = true;
        a.applicationInfo = applicationInfo(g);
        a.nonLocalizedLabel = g.label;
        a.processName = g.pkg;
        a.taskAffinity = g.pkg;
        return a;
    }

    public static ResolveInfo resolve(App g) {
        ResolveInfo r = new ResolveInfo();
        r.activityInfo = launcher(g);
        r.nonLocalizedLabel = g.label;
        r.resolvePackageName = g.pkg;
        return r;
    }
}
