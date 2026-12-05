package android.view;

import android.content.Context;

/**
 * Desktop JVM shim for android.view.View carrying LayoutParams and tag
 * for verbatim AOSP ReorderAlgorithm and ViewCluster.
 */
public class View {
    private ViewGroup.LayoutParams mLayoutParams;
    private Object mTag;

    public View() {
    }

    public View(Context context) {
    }

    public ViewGroup.LayoutParams getLayoutParams() {
        return mLayoutParams;
    }

    public void setLayoutParams(ViewGroup.LayoutParams params) {
        mLayoutParams = params;
    }

    public Object getTag() {
        return mTag;
    }

    public void setTag(Object tag) {
        mTag = tag;
    }
}
