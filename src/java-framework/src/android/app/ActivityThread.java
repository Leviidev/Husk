package android.app;

/** The hidden ActivityThread apps reach by reflection for the process's Application (ActivityThread.currentApplication() and
 *  friends): one per process, answering from what AppRunner set up. */
public final class ActivityThread {
    private static final ActivityThread sCurrent = new ActivityThread();
    private static final java.util.Map<husk.Processes.State, ActivityThread> sProcesses = new java.util.HashMap<>();
    public static synchronized void huskReset() {
        sProcesses.clear(); sCurrent.mPackages.clear(); sCurrent.mResourcePackages.clear(); sCurrent.mAllApplications.clear();
        sCurrent.mInitialApplication = null; sCurrent.mBoundApplication = null; sCurrent.mProviderMap.clear();
    }
    /* What packers and plugin loaders walk by reflection (AOSP's names): the APK record by package, the bound app's data, the
       first Application and all of them. AppRunner fills them in at launch; a loader shell may change them. */
    static volatile ActivityThread sCurrentActivityThread = sCurrent;
    final android.util.ArrayMap<String, java.lang.ref.WeakReference<LoadedApk>> mPackages = new android.util.ArrayMap<>();
    final android.util.ArrayMap<String, java.lang.ref.WeakReference<LoadedApk>> mResourcePackages = new android.util.ArrayMap<>();
    AppBindData mBoundApplication;
    Application mInitialApplication;
    final java.util.ArrayList<Application> mAllApplications = new java.util.ArrayList<>();
    Instrumentation mInstrumentation = new Instrumentation();
    final android.util.ArrayMap<Object, Object> mProviderMap = new android.util.ArrayMap<>();
    final ApplicationThread mAppThread = new ApplicationThread();

    /* AOSP's is an IApplicationThread.Stub. It stays an inner class: libraries go from RuntimeInit.getApplicationObject() to
       the ActivityThread through its this$0. */
    private class ApplicationThread extends android.os.Binder {}

    static final class AppBindData {
        LoadedApk info;
        String processName;
        android.content.pm.ApplicationInfo appInfo;
        java.util.List<android.content.pm.ProviderInfo> providers = new java.util.ArrayList<>();
        android.content.ComponentName instrumentationName;
        android.content.res.Configuration config;
        boolean restrictedBackupMode, persistent;
    }

    /** Husk: the app is starting (AppRunner.run), before its Application is made. As ActivityThread.attach, publish the main
     *  process's ApplicationThread; Husk's processes share framework classes, so RuntimeInit holds only this one. */
    public static void huskAttach() { com.android.internal.os.RuntimeInit.setApplicationObject(sCurrent.mAppThread); }
    /** Husk: the app's Application was made (AppRunner.run). */
    public static void huskBind(Application app) {
        ActivityThread t = currentActivityThread();
        LoadedApk apk = LoadedApk.self();
        apk.huskSetApplication(app);
        AppBindData d = new AppBindData();
        d.info = apk;
        d.appInfo = apk.getApplicationInfo();
        d.processName = husk.Processes.current().name;
        t.mBoundApplication = d;
        t.mInitialApplication = app;
        t.mPackages.put(apk.getPackageName(), new java.lang.ref.WeakReference<>(apk));
        t.mResourcePackages.put(apk.getPackageName(), new java.lang.ref.WeakReference<>(apk));
        t.huskAddApplication(app);
    }
    public Application huskInitialApplication() { return mInitialApplication; }
    public void huskAddApplication(Application app) { synchronized (mAllApplications) { if (!mAllApplications.contains(app)) mAllApplications.add(app); } }

    public static synchronized ActivityThread currentActivityThread() {
        husk.Processes.State process = husk.Processes.current();
        if (process == husk.Processes.main()) return sCurrent;
        ActivityThread t = sProcesses.get(process);
        if (t == null) { t = new ActivityThread(); sProcesses.put(process, t); }
        return t;
    }
    public static Application currentApplication() { return husk.AppRunner.application(); }
    public Instrumentation getInstrumentation() { return mInstrumentation; }
    public ApplicationThread getApplicationThread() { return mAppThread; }
    public static String currentPackageName() { Application a = currentApplication(); return a != null ? a.getPackageName() : null; }
    public static String currentOpPackageName() { return currentPackageName(); }
    public static String currentProcessName() { return husk.Processes.current().name; }
    public static boolean isSystem() { return false; }

    public Application getApplication() { return currentApplication(); }
    public String getProcessName() { return currentProcessName(); }
    public android.content.Context getSystemContext() { return currentApplication(); }
    public android.os.Looper getLooper() { return android.os.Looper.getMainLooper(); }
    public android.os.Handler getHandler() { return new android.os.Handler(android.os.Looper.getMainLooper()); }
    public android.content.res.Configuration getConfiguration() { Application a = currentApplication(); return a != null ? a.getResources().getConfiguration() : new android.content.res.Configuration(); }
    // ---- generated by tools/compat/fillmembers.py: the platform's members this class does not write (signatures only)
    public static final boolean DEBUG_BROADCAST = false;
    public static final boolean DEBUG_CONFIGURATION = false;
    public static final boolean DEBUG_MEMORY_TRIM = false;
    public static final boolean DEBUG_ORDER = false;
    public static final long INVALID_PROC_STATE_SEQ = -1L;
    public static final java.lang.String PROC_START_SEQ_IDENT = "seq=";
    public static final int SERVICE_DONE_EXECUTING_ANON = 0;
    public static final int SERVICE_DONE_EXECUTING_REBIND = 3;
    public static final int SERVICE_DONE_EXECUTING_START = 1;
    public static final int SERVICE_DONE_EXECUTING_STOP = 2;
    public static final int SERVICE_DONE_EXECUTING_UNBIND = 4;
    public static final java.lang.String TAG = "ActivityThread";
    public static android.app.ActivityThread createSystemActivityThreadForTesting() { return null; }
    public static android.content.AttributionSource currentAttributionSource() { return null; }
    public static android.content.Context currentSystemContext() { return null; }
    public static void dumpBitmapsProto(android.util.proto.ProtoOutputStream p0, int p1, java.lang.String p2, java.lang.String p3) {}
    public static void dumpMemInfoTable(android.util.proto.ProtoOutputStream p0, android.os.Debug.MemoryInfo p1, boolean p2, boolean p3, long p4, long p5, long p6, long p7, long p8, long p9) {}
    public static void dumpMemInfoTable(java.io.PrintWriter p0, android.os.Debug.MemoryInfo p1, boolean p2, boolean p3, boolean p4, boolean p5, int p6, java.lang.String p7, long p8, long p9, long p10, long p11, long p12, long p13) {}
    public static android.content.Intent getIntentBeingBroadcast() { return null; }
    public static void initializeMainlineModules() {}
    public static boolean isProtectedBroadcast(android.content.Intent p0) { return false; }
    public static boolean isProtectedComponent(android.content.pm.ActivityInfo p0) { return false; }
    public static boolean isProtectedComponent(android.content.pm.ServiceInfo p0) { return false; }
    public static void main(java.lang.String[] p0) {}
    public static android.app.ActivityThread systemMain() { return null; }
    public static void throwIfNotInstrumenting() {}
    public static void updateHttpProxy(android.content.Context p0) {}
    public void addConfigurationChangedListener(java.util.concurrent.Executor p0, java.util.function.Consumer p1) {}
    public void applyConfigurationToResources(android.content.res.Configuration p0) {}
    public java.util.ArrayList collectComponentCallbacks(boolean p0) { return new java.util.ArrayList(); }
    public void countLaunchingActivities(int p0) {}
    public android.content.Context createDisplayContextIfNeeded(android.content.Context p0, android.app.ActivityThread.ReceiverData p1) { return null; }
    public android.content.Context createSystemUiContextForTesting(int p0) { return null; }
    public java.util.Map getActivitiesToBeDestroyed() { return new java.util.HashMap(); }
    public android.app.Activity getActivity(android.os.IBinder p0) { return null; }
    public android.app.ActivityThread.ActivityClientRecord getActivityClient(android.os.IBinder p0) { return null; }
    public java.util.concurrent.Executor getExecutor() { return null; }
    public android.app.Activity getLastCreatedActivity() { return null; }
    public android.app.LoadedApk getPackageInfoNoCheck(android.content.pm.ApplicationInfo p0) { return LoadedApk.self(); }
    public java.lang.String getProfileFilePath() { return null; }
    public android.content.Context getSystemUiContext() { return null; }
    public android.content.Context getSystemUiContext(int p0) { return null; }
    public android.content.Context getSystemUiContextNoCreate() { return null; }
    public void handleActivityConfigurationChanged(android.app.ActivityThread.ActivityClientRecord p0, android.content.res.Configuration p1, int p2, android.window.ActivityWindowInfo p3) {}
    public void handleApplicationInfoChanged(android.content.pm.ApplicationInfo p0) {}
    public void handleAttachSplashScreenView(android.app.ActivityThread.ActivityClientRecord p0, android.window.SplashScreenView.SplashScreenViewParcelable p1, android.view.SurfaceControl p2) {}
    public void handleConfigurationChanged(android.content.res.Configuration p0, int p1) {}
    public void handleDestroyActivity(android.app.ActivityThread.ActivityClientRecord p0, boolean p1, boolean p2, java.lang.String p3) {}
    public void handleInstallProvider(android.content.pm.ProviderInfo p0) {}
    public void handleNewIntent(android.app.ActivityThread.ActivityClientRecord p0, java.util.List p1) {}
    public void handlePictureInPictureRequested(android.app.ActivityThread.ActivityClientRecord p0) {}
    public void handlePictureInPictureStateChanged(android.app.ActivityThread.ActivityClientRecord p0, android.app.PictureInPictureUiState p1) {}
    public void handleRelaunchActivityLocally(android.os.IBinder p0) {}
    public void handleResumeActivity(android.app.ActivityThread.ActivityClientRecord p0, boolean p1, boolean p2, boolean p3, java.lang.String p4) {}
    public void handleSendResult(android.app.ActivityThread.ActivityClientRecord p0, java.util.List p1, java.lang.String p2) {}
    public void handleSystemApplicationInfoChanged(android.content.pm.ApplicationInfo p0) {}
    public void handleTopResumedActivityChanged(android.app.ActivityThread.ActivityClientRecord p0, boolean p1, java.lang.String p2) {}
    public void handleTranslucentConversionComplete(android.os.IBinder p0, boolean p1) {}
    public void handleWindowContextWindowRemoval(android.os.IBinder p0) {}
    public void installSystemApplicationInfo(android.content.pm.ApplicationInfo p0, java.lang.ClassLoader p1) {}
    public void installSystemProviders(java.util.List p0) {}
    public boolean isHandleSplashScreenExit(android.os.IBinder p0) { return false; }
    public boolean isInDensityCompatMode() { return false; }
    public boolean isProfiling() { return false; }
    public void onNewSceneTransitionInfo(android.os.IBinder p0, android.app.ActivityOptions.SceneTransitionInfo p1) {}
    public android.app.LoadedApk peekPackageInfo(java.lang.String p0, boolean p1) { return LoadedApk.self().getPackageName().equals(p0) ? LoadedApk.self() : null; }
    public void performRestartActivity(android.app.ActivityThread.ActivityClientRecord p0, boolean p1) {}
    public boolean performResumeActivity(android.app.ActivityThread.ActivityClientRecord p0, boolean p1, java.lang.String p2) { return false; }
    public void registerSplashScreenManager(android.window.SplashScreen.SplashScreenManagerGlobal p0) {}
    public void removeConfigurationChangedListener(java.util.function.Consumer p0) {}
    public void reportRefresh(android.app.ActivityThread.ActivityClientRecord p0) {}
    public void reportRelaunch(android.app.ActivityThread.ActivityClientRecord p0) {}
    public android.content.pm.ActivityInfo resolveActivityInfo(android.content.Intent p0) { return null; }
    public void sendActivityResult(android.os.IBinder p0, java.lang.String p1, int p2, int p3, android.content.Intent p4) {}
    public void stopProfiling() {}
    public void updatePendingActivityConfiguration(android.os.IBinder p0, android.content.res.Configuration p1) {}
    public void updatePendingConfiguration(android.content.res.Configuration p0) {}
    public void updateProcessState(int p0, boolean p1) {}
    // ---- end of generated members
    // ---- generated by tools/compat/genstubs.py: the platform's nested classes this class does not write
    public static final class ActivityClientRecord {
        private final java.util.HashMap<String, Object> huskProps = new java.util.HashMap<>();
        public android.os.IBinder assistToken;
        public android.os.IBinder initialCallerInfoAccessToken;
        public boolean isForward;
        public android.os.IBinder mTaskFragmentToken;
        public android.app.LoadedApk packageInfo;
        public android.os.IBinder shareableActivityToken;
        public android.os.IBinder token;
        public ActivityClientRecord() {}
        public android.window.ActivityWindowInfo getActivityWindowInfo() { return (android.window.ActivityWindowInfo) huskProps.get("ActivityWindowInfo"); }
        public int getLifecycleState() { return (huskProps.get("LifecycleState") instanceof Integer ? (Integer) huskProps.get("LifecycleState") : 0); }
        public java.lang.String getStateString() { return (java.lang.String) huskProps.get("StateString"); }
        public boolean isPersistable() { return (huskProps.get("Persistable") instanceof Boolean ? (Boolean) huskProps.get("Persistable") : false); }
        public boolean isVisibleFromServer() { return (huskProps.get("VisibleFromServer") instanceof Boolean ? (Boolean) huskProps.get("VisibleFromServer") : false); }
        public void setState(int p0) { huskProps.put("State", Integer.valueOf(p0)); }
    }
    public static final class ReceiverData extends android.content.BroadcastReceiver.PendingResult {
        private final java.util.HashMap<String, Object> huskProps = new java.util.HashMap<>();
        public ReceiverData(android.content.Intent p0, int p1, java.lang.String p2, android.os.Bundle p3, boolean p4, boolean p5, boolean p6, android.os.IBinder p7, int p8, int p9, java.lang.String p10) { super(); }
        ReceiverData() { this((android.content.Intent) null, (int) 0, (java.lang.String) null, (android.os.Bundle) null, (boolean) false, (boolean) false, (boolean) false, (android.os.IBinder) null, (int) 0, (int) 0, (java.lang.String) null); }
    }
    // ---- end of generated nested classes
}
