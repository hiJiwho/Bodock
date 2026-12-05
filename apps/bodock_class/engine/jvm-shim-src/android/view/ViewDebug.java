package android.view;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/**
 * Desktop JVM shim for android.view.ViewDebug.
 */
public class ViewDebug {
    @Retention(RetentionPolicy.SOURCE)
    public @interface ExportedProperty {
        String category() default "";
    }
}
