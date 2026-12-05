package android.util;

import java.util.LinkedHashMap;

/**
 * Desktop JVM shim for android.util.ArrayMap.
 */
public class ArrayMap<K, V> extends LinkedHashMap<K, V> {
    public ArrayMap() {
        super();
    }
}
