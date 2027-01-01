package android.opengl;

import java.util.ArrayList;
import javax.microedition.khronos.egl.EGL10;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.egl.EGLContext;
import javax.microedition.khronos.egl.EGLDisplay;
import javax.microedition.khronos.egl.EGLSurface;
import javax.microedition.khronos.opengles.GL10;

/** The renderer runs on Husk's GL thread (husk-tl-dvm-android.c), which owns the EGL context on the app's screen. */
public class GLSurfaceView extends android.view.SurfaceView implements android.view.SurfaceHolder.Callback2 {
    public static final int RENDERMODE_WHEN_DIRTY = 0, RENDERMODE_CONTINUOUSLY = 1, DEBUG_CHECK_GL_ERROR = 1, DEBUG_LOG_GL_CALLS = 2;
    public interface Renderer { void onSurfaceCreated(GL10 gl, EGLConfig config); void onSurfaceChanged(GL10 gl, int w, int h); void onDrawFrame(GL10 gl); }
    public interface EGLConfigChooser { EGLConfig chooseConfig(EGL10 egl, EGLDisplay display); }
    public interface EGLContextFactory { EGLContext createContext(EGL10 egl, EGLDisplay d, EGLConfig c); void destroyContext(EGL10 egl, EGLDisplay d, EGLContext c); }
    public interface EGLWindowSurfaceFactory { EGLSurface createWindowSurface(EGL10 egl, EGLDisplay d, EGLConfig c, Object w); void destroySurface(EGL10 egl, EGLDisplay d, EGLSurface s); }
    public interface GLWrapper { javax.microedition.khronos.opengles.GL wrap(javax.microedition.khronos.opengles.GL gl); }

    private Renderer renderer;
    private int version = 1, renderMode = RENDERMODE_CONTINUOUSLY;
    private boolean versionSet;
    private EGLContextFactory contextFactory;
    private volatile boolean dirty = true, started, paused;
    private final ArrayList<Runnable> queue = new ArrayList<>();

    public GLSurfaceView(android.content.Context c) { this(c, null); }
    public GLSurfaceView(android.content.Context c, android.util.AttributeSet a) { super(c, a); getHolder().addCallback(this); }
    public void surfaceCreated(android.view.SurfaceHolder h) { start(); }
    /** A new size for the surface (the view was laid out again: bars hidden, rotated): the GL thread tells the renderer. */
    public void surfaceChanged(android.view.SurfaceHolder h, int format, int w, int ht) { if (w > 0 && ht > 0) { resized = ((long) w << 32) | ht; requestRender(); } }
    private volatile long resized;
    /** @hide Husk's GL thread: the size to give onSurfaceChanged, once (0: none new). */
    public final long huskTakeResize() { long r = resized; resized = 0; return r; }
    /** The renderer's surface occupies this rectangle inside the host window, not necessarily the entire screen. */
    public final void huskSurfaceRect(int[] rect) { getLocationOnScreen(rect); rect[2] = getWidth(); rect[3] = getHeight(); }
    public void surfaceDestroyed(android.view.SurfaceHolder h) {}
    public void surfaceRedrawNeeded(android.view.SurfaceHolder h) { requestRender(); }
    public void surfaceRedrawNeededAsync(android.view.SurfaceHolder h, Runnable done) { requestRender(); done.run(); }
    public void setRenderer(Renderer r) { renderer = r; if (isAttachedToWindow()) start(); }
    public void setEGLContextClientVersion(int v) { version = v; versionSet = true; }
    public void setEGLConfigChooser(EGLConfigChooser c) {}
    public void setEGLConfigChooser(boolean depth) {}
    public void setEGLConfigChooser(int r, int g, int b, int a, int depth, int stencil) {}
    public void setEGLContextFactory(EGLContextFactory f) { contextFactory = f; }
    public void setEGLWindowSurfaceFactory(EGLWindowSurfaceFactory f) {}
    public void setGLWrapper(GLWrapper w) {}
    public void setDebugFlags(int f) {}
    public int getDebugFlags() { return 0; }
    public void setPreserveEGLContextOnPause(boolean b) {}
    public boolean getPreserveEGLContextOnPause() { return true; }
    public void setRenderMode(int m) { renderMode = m; dirty = true; }
    public int getRenderMode() { return renderMode; }
    public void requestRender() { dirty = true; husk.Native.requestRender(); }
    public void onPause() { paused = true; }
    /* the process this view belongs to was killed (Process.killProcess with a new activity of the app's own on its way): on Android
       its GL thread dies with it, so its renderer never draws again -- a paused GameMaker runner blocks in onDrawFrame for good,
       and with it Husk's one render thread */
    private static volatile int sProcessGeneration;
    private final int mGeneration = sProcessGeneration;
    /** @hide */
    public static void huskProcessKilled() { sProcessGeneration++; }
    /** @hide Husk's GL thread: one frame, unless the view is paused or its process is gone. */
    public final void huskDrawFrame(GL10 gl) { if (paused || renderer == null || mGeneration != sProcessGeneration) return; renderer.onDrawFrame(gl); }
    public void onResume() { paused = false; dirty = true; }
    public void queueEvent(Runnable r) { synchronized (queue) { queue.add(r); } husk.Native.requestRender(); }
    @Override protected void onAttachedToWindow() { super.onAttachedToWindow(); start(); }
    private void start() {
        if (renderer == null || started || !isAttachedToWindow() || getWidth() <= 0 || getHeight() <= 0) return;
        started = true;
        // an app with its own context factory asks for its GL ES version there (EGL_CONTEXT_CLIENT_VERSION), not here
        if (!versionSet && contextFactory != null) {
            try {
                EGL10 egl = (EGL10) EGLContext.getEGL();
                EGLDisplay d = egl.eglGetDisplay(EGL10.EGL_DEFAULT_DISPLAY);
                EGLConfig[] cfg = new EGLConfig[1];
                egl.eglChooseConfig(d, null, cfg, 1, new int[1]);
                EGLContext probe = contextFactory.createContext(egl, d, cfg[0]);
                version = Math.max(1, EGLContext.huskRequestedVersion());
                // made off the render thread, that is a real context of its own: the render thread makes the one the app draws with
                if (probe != null && probe != EGL10.EGL_NO_CONTEXT) try { contextFactory.destroyContext(egl, d, probe); } catch (RuntimeException e) { }
            } catch (RuntimeException e) {
                android.util.Log.w("GLSurfaceView", "the app's EGLContextFactory threw: " + e);
                version = 2;
            }
        }
        husk.Native.startGL(this, renderer, version);
        husk.ViewRoot.huskGLTakesScreen();
    }

    private static HuskGL10 sGL;
    /** @hide The GL10 object EGLContext.getGL() hands out. */
    public static synchronized javax.microedition.khronos.opengles.GL huskGL() { if (sGL == null) sGL = new HuskGL10(); return sGL; }

    /** Husk's GL thread, each frame: queued events, then whether to draw. */
    public final boolean huskBeginFrame() {
        ArrayList<Runnable> run;
        synchronized (queue) { run = new ArrayList<>(queue); queue.clear(); }
        /* a killed process's GL thread is gone: what it queued never runs (a paused GameMaker runner's pause event waits for good) */
        if (mGeneration != sProcessGeneration) return false;
        for (Runnable r : run) r.run();
        if (paused) return false;
        if (renderMode == RENDERMODE_CONTINUOUSLY) return true;
        boolean d = dirty; dirty = false; return d;
    }
}
