package com.launcher3.launcher3_app;

import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetHostView;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.util.SizeF;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.TextView;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.Collections;
import java.util.Map;

import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

/**
 * Flutter PlatformViewFactory rendering real Android AppWidgetHostViews inside
 * Flutter's workspace grid cells for viewType {@code com.launcher3.flutter/app_widget_view}.
 */
public class AndroidAppWidgetViewFactory extends PlatformViewFactory {
    public static final String VIEW_TYPE = "com.launcher3.flutter/app_widget_view";

    private final AppWidgetManager appWidgetManager;
    private final AppWidgetHost appWidgetHost;

    public AndroidAppWidgetViewFactory(
        @NonNull AppWidgetManager appWidgetManager,
        @NonNull AppWidgetHost appWidgetHost
    ) {
        super(StandardMessageCodec.INSTANCE);
        this.appWidgetManager = appWidgetManager;
        this.appWidgetHost = appWidgetHost;
    }

    @NonNull
    @Override
    public PlatformView create(
        @Nullable Context context,
        int viewId,
        @Nullable Object args
    ) {
        int appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
        int requestedWidthDp = 0;
        int requestedHeightDp = 0;

        if (args instanceof Map<?, ?> params) {
            Object rawId = params.get("appWidgetId");
            if (rawId instanceof Number number) {
                appWidgetId = number.intValue();
            } else if (rawId instanceof String str) {
                try {
                    appWidgetId = Integer.parseInt(str);
                } catch (NumberFormatException ignored) {
                    appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
                }
            }
            Object rawW = params.get("widthDp");
            if (rawW instanceof Number number) {
                requestedWidthDp = number.intValue();
            }
            Object rawH = params.get("heightDp");
            if (rawH instanceof Number number) {
                requestedHeightDp = number.intValue();
            }
        }

        return new AndroidAppWidgetPlatformView(
            context,
            appWidgetManager,
            appWidgetHost,
            appWidgetId,
            requestedWidthDp,
            requestedHeightDp
        );
    }

    private static final class AndroidAppWidgetPlatformView implements PlatformView {
        private final FrameLayout container;
        @Nullable
        private final AppWidgetHostView hostView;
        @Nullable
        private final View.OnLayoutChangeListener layoutChangeListener;
        private int lastWidthDp = -1;
        private int lastHeightDp = -1;

        AndroidAppWidgetPlatformView(
            @Nullable Context context,
            @NonNull AppWidgetManager appWidgetManager,
            @NonNull AppWidgetHost appWidgetHost,
            int appWidgetId,
            int requestedWidthDp,
            int requestedHeightDp
        ) {
            Context safeContext = context;
            if (safeContext == null) {
                throw new IllegalArgumentException("Context must not be null for AndroidAppWidgetPlatformView");
            }
            this.container = new FrameLayout(safeContext);
            this.container.setLayoutParams(
                new ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            );
            this.container.setClipChildren(true);
            this.container.setClipToPadding(true);

            AppWidgetProviderInfo info = appWidgetId > 0
                ? appWidgetManager.getAppWidgetInfo(appWidgetId)
                : null;

            if (appWidgetId > 0 && info != null && safeContext != null) {
                AppWidgetHostView created = appWidgetHost.createView(safeContext, appWidgetId, info);
                created.setAppWidget(appWidgetId, info);
                created.setPadding(0, 0, 0, 0);
                FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                );
                this.container.addView(created, lp);
                this.hostView = created;

                int initW = requestedWidthDp > 0 ? requestedWidthDp : Math.max(40, info.minWidth);
                int initH = requestedHeightDp > 0 ? requestedHeightDp : Math.max(40, info.minHeight);
                applyWidgetSize(created, initW, initH);

                this.layoutChangeListener = (v, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {
                    int widthPx = right - left;
                    int heightPx = bottom - top;
                    if (widthPx <= 0 || heightPx <= 0) {
                        return;
                    }
                    float density = v.getResources().getDisplayMetrics().density;
                    if (density <= 0f) {
                        density = 1f;
                    }
                    int widthDp = Math.max(1, Math.round(widthPx / density));
                    int heightDp = Math.max(1, Math.round(heightPx / density));
                    if (widthDp != lastWidthDp || heightDp != lastHeightDp) {
                        applyWidgetSize(created, widthDp, heightDp);
                    }
                };
                this.container.addOnLayoutChangeListener(this.layoutChangeListener);
            } else {
                this.hostView = null;
                this.layoutChangeListener = null;
                if (safeContext != null) {
                    TextView fallback = new TextView(safeContext);
                    fallback.setText("Widget unavailable");
                    fallback.setGravity(Gravity.CENTER);
                    fallback.setTextColor(0xCCB0B8C8);
                    this.container.addView(
                        fallback,
                        new FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT
                        )
                    );
                }
            }
        }

        private void applyWidgetSize(@NonNull AppWidgetHostView view, int widthDp, int heightDp) {
            lastWidthDp = widthDp;
            lastHeightDp = heightDp;
            Bundle options = new Bundle();
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    view.updateAppWidgetSize(
                        options,
                        Collections.singletonList(new SizeF((float) widthDp, (float) heightDp))
                    );
                } else {
                    updateAppWidgetSizeLegacy(view, options, widthDp, heightDp);
                }
            } catch (Exception ignored) {
                // Keep widget view attached even if provider rejects size options.
            }
        }

        @SuppressWarnings("deprecation")
        private static void updateAppWidgetSizeLegacy(
            @NonNull AppWidgetHostView view,
            @NonNull Bundle options,
            int widthDp,
            int heightDp
        ) {
            view.updateAppWidgetSize(options, widthDp, heightDp, widthDp, heightDp);
        }

        @NonNull
        @Override
        public View getView() {
            return container;
        }

        @Override
        public void dispose() {
            if (layoutChangeListener != null) {
                container.removeOnLayoutChangeListener(layoutChangeListener);
            }
            if (hostView != null) {
                container.removeView(hostView);
            }
            container.removeAllViews();
        }
    }
}
