import android.app.ActivityThread;
import android.app.Application;
import android.os.Binder;
import android.os.IBinder;
import com.android.internal.os.RuntimeInit;
import husk.Processes;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import sun.misc.Unsafe;

/** Libraries find the ActivityThread by reflection: RuntimeInit.mApplicationObject, then the ApplicationThread's this$0. */
public class RuntimeInitTest {
    static Field field(Class<?> owner, String name) throws Exception {
        Field f = owner.getDeclaredField(name); f.setAccessible(true); return f;
    }
    static Object call(Object target, String name) throws Exception {
        Method m = target.getClass().getDeclaredMethod(name); m.setAccessible(true); return m.invoke(target);
    }
    static void expect(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

    public static void main(String[] args) throws Exception {
        Unsafe unsafe = (Unsafe)field(Unsafe.class, "theUnsafe").get(null);
        // The host JDK has no Husk runtime to name the main process.
        Constructor<Processes.State> state = Processes.State.class.getDeclaredConstructor(String.class, int.class);
        state.setAccessible(true);
        Processes.State main = state.newInstance("app", 4242);
        field(Processes.class, "sMain").set(null, main);
        main.application = (Application)unsafe.allocateInstance(Application.class);

        expect(RuntimeInit.getApplicationObject() == null, "published before attach");
        ActivityThread.huskAttach();
        IBinder app = (IBinder)field(RuntimeInit.class, "mApplicationObject").get(null);
        expect(app instanceof Binder, "mApplicationObject is not a Binder: " + app);
        expect(app == RuntimeInit.getApplicationObject(), "getApplicationObject differs from mApplicationObject");
        expect(app.getClass().getName().equals("android.app.ActivityThread$ApplicationThread"), app.getClass().getName());
        Object thread = field(app.getClass(), "this$0").get(app);
        expect(thread == ActivityThread.currentActivityThread(), "this$0 is not the current ActivityThread");
        expect(call(thread, "getApplicationThread") == app, "getApplicationThread differs");
        expect(call(thread, "getApplication") == main.application, "getApplication is not the app's");

        // Another process shares the field; the ActivityThread behind it still answers for the caller's process.
        Processes.State remote = Processes.named("app:remote");
        remote.application = (Application)unsafe.allocateInstance(Application.class);
        try (Processes.Scope ignored = Processes.enter(remote)) {
            expect(RuntimeInit.getApplicationObject() == app, "remote process replaced the main ApplicationThread");
            expect(call(thread, "getApplication") == remote.application, "getApplication is not the remote process's");
        }

        ActivityThread.huskReset();
        expect(RuntimeInit.getApplicationObject() == app && field(app.getClass(), "this$0").get(app) == ActivityThread.currentActivityThread(),
               "reset left a stale ApplicationThread");
        System.out.println("PASS: RuntimeInit.mApplicationObject -> ApplicationThread.this$0 -> ActivityThread, main and secondary processes");
    }
}
