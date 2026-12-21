package android.os;

import java.util.Map;

/**
 * Android's registry of system services. Hidden API, and Husk runs no system services behind binder, so it has none to give:
 * every lookup finds nothing. Apps still look it up by reflection (an archiver did in its Application's static initialiser,
 * and with the class missing it called a null Method and died), so the class and its methods have to be there.
 */
public final class ServiceManager {
    private ServiceManager() {}

    public static IBinder getService(String name) { return null; }
    public static IBinder checkService(String name) { return null; }
    public static IBinder waitForService(String name) { return null; }
    public static IBinder waitForDeclaredService(String name) { return null; }
    public static boolean isDeclared(String name) { return false; }
    public static String[] getDeclaredInstances(String iface) { return new String[0]; }
    public static IBinder getServiceOrThrow(String name) throws ServiceNotFoundException { throw new ServiceNotFoundException(name); }
    public static void addService(String name, IBinder service) {}
    public static void addService(String name, IBinder service, boolean allowIsolated) {}
    public static void addService(String name, IBinder service, boolean allowIsolated, int dumpPriority) {}
    public static String[] listServices() { return new String[0]; }
    public static void initServiceCache(Map<String, IBinder> cache) {}

    public static class ServiceNotFoundException extends Exception {
        public ServiceNotFoundException(String name) { super("No service published for: " + name); }
    }
}
