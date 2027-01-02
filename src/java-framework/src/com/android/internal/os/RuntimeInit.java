package com.android.internal.os;

import android.os.IBinder;

/** The hidden RuntimeInit's record of the process's ApplicationThread (set by ActivityThread.huskAttach), which libraries read
 *  by reflection to find the ActivityThread. */
public class RuntimeInit {
    private static IBinder mApplicationObject;
    public static final void setApplicationObject(IBinder app) { mApplicationObject = app; }
    public static final IBinder getApplicationObject() { return mApplicationObject; }
}
