/// Bo-dock Layer 0 Microkernel public barrel exports:
/// - Bo-dock Design System, Colors, Branded Plugin Logos ([BodockColors], [BodockPluginLogo])
/// - 4-Tier `.BDM` Spec, Encrypted A/B Slot Store, Root Bridge, `dart_eval` EVC Runtime
/// - Module models, syscalls, hot-swap manager, and L0 Kernel Auto-Updater
/// - Pure `dart_eval` Module Renderer ([BodockModuleView]), Web Container, Launcher, Store & OOBE
/// - Minimal shared host services required by Bo-dock / Teacher Web shells
library;

export 'src/theme/bodock_design_system.dart';
export 'src/theme/bodock_accessibility_theme.dart';
export 'src/models/bodock_module.dart';
export 'src/models/bodock_native_modules.dart';
export 'src/models/bodock_room_notice.dart';
export 'src/models/bodock_message_ack.dart';
export 'src/syscalls/bodock_syscalls.dart';
export 'src/runtime/bodock_module_manager.dart';
export 'src/runtime/bodock_kernel_update_service.dart';
export 'src/runtime/bodock_module_view.dart';
export 'src/runtime/bodock_window_policy.dart';
export 'src/runtime/bodock_sub_window_args.dart';
export 'src/runtime/bodock_native_window_launcher_stub.dart'
    if (dart.library.io) 'src/runtime/bodock_native_window_launcher_io.dart';
export 'src/runtime/bodock_picked_file.dart';
export 'src/runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) 'src/runtime/bodock_web_platform_web.dart'
    show
        bodockWebIsMobileBrowser,
        bodockWebIsPopupMode,
        bodockWebIsChromeHidden,
        bodockWebPopupModuleId,
        bodockWebCloseWindow,
        bodockWebSupportsFullscreen,
        bodockWebIsFullscreen,
        bodockWebToggleFullscreen,
        bodockWebModulePopupUrl,
        bodockWebOpenModulePopup,
        bodockWebSupportsFilePicker,
        bodockWebPickFile,
        bodockWebOpenExternalUrl,
        bodockWebStartGoogleOAuth,
        bodockWebConsumeOAuthCallbackParams,
        bodockWebNavigate,
        bodockWebRestoreSsoSession,
        bodockWebTriggerSsoLogout,
        bodockWebListenCloudSession,
        bodockWebBroadcastCloudSession,
        bodockWebResetCloudSessionBusForTest,
        kBodockWebBdmSandboxPolicy,
        bodockScrubQueryParamsFromUri,
        bodockWebScrubQueryParams,
        bodockWebRevokeObjectUrl,
        bodockWebDebugOnScrubQueryParams,
        bodockWebDebugOnRevokeObjectUrl;
export 'src/services/bell_schedule_calculator.dart';
export 'src/services/meal_dish_parser.dart';
export 'src/services/task_quick_parser.dart';
export 'src/services/bodock_class_task_sync.dart';
export 'src/services/cp949_decoder.dart';
export 'src/services/drive_write_service.dart';
export 'src/services/document_tools_service.dart';
export 'src/services/boardest_migration_loader.dart';
export 'src/services/sleep_scheduler_service.dart';
export 'src/services/teacher_parity_service.dart';
export 'src/ui/bodock_custom_title_bar.dart';
export 'src/ui/bodock_store_view.dart';
export 'src/ui/bodock_integrated_module_view.dart'
    show
        bodockLooksLikeRawJson,
        bodockSanitizeDisplayText,
        kBodockDefaultSanitizedFallback;
export 'src/ui/bodock_clock_timer_panel.dart';
export 'src/ui/bodock_noise_meter_panel.dart';
export 'src/ui/bodock_random_dice_panel.dart';
export 'src/ui/bodock_team_scoreboard_panel.dart';
export 'src/ui/bodock_video_player_panel.dart';
export 'src/ui/bodock_academic_calendar_panel.dart';
export 'src/ui/bodock_memo_panel.dart';
export 'src/ui/bodock_search_panel.dart';
export 'src/ui/bodock_pen_dock_view.dart';
export 'src/oobe/bodock_brand_identity.dart';
export 'src/oobe/bodock_oobe_bridge.dart';
export 'src/ui/bodock_oobe_fallback.dart';
export 'src/ui/bodock_bootstrap_host.dart';
export 'src/ui/bodock_bootstrap_screen.dart';
export 'src/ui/bodock_local_qr_view.dart';
export 'src/ui/bodock_module_launcher.dart';
export 'src/ui/bodock_module_sub_window_app.dart';
export 'src/runtime/bodock_cloud_session_signal_stub.dart'
    if (dart.library.io) 'src/runtime/bodock_cloud_session_signal_io.dart';
export 'src/ui/bodock_modal_overlay_registry.dart';
export 'src/ui/bodock_tbp_close_diag_stub.dart'
    if (dart.library.io) 'src/ui/bodock_tbp_close_diag_io.dart';
export 'src/evc/bodock_bdm_spec.dart';
export 'src/evc/bodock_module_crypto.dart';
export 'src/evc/bodock_ab_slot_store.dart';
export 'src/evc/bodock_root_bridge.dart';
export 'src/evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) 'src/evc/bodock_evc_runtime_web.dart';
export 'src/evc/bodock_native_pen_engine.dart';
export 'src/evc/bodock_native_webview.dart';
export 'src/services/bodock_classroom_identity_service.dart';
export 'src/runtime/bodock_root_module_manifest.dart';
export 'src/runtime/bodock_domains.dart';
export 'src/runtime/bodock_rtdb_config.dart';
export 'src/runtime/bodock_rtdb_paths.dart';
export 'src/services/bodock_tbp_link_service.dart';
export 'src/services/bodock_tbp_link_store.dart';
export 'src/services/bodock_tbp_storage_service.dart';
export 'src/ui/bodock_monthly_meal_calendar_dialog.dart';
export 'src/ui/bodock_tbp_creator_dialog.dart';
export 'src/ui/bodock_tbp_dhash_engine.dart';
export 'src/ui/bodock_tbp_viewer_dialog.dart';
export 'src/models/bodock_store_curation.dart';
export 'src/services/bodock_connectivity_service.dart';
export 'src/services/bodock_error_sanitizer.dart';
export 'src/services/bodock_class_session_service.dart';
export 'src/services/bodock_backup_export_service.dart';
export 'src/services/bodock_url_policy.dart';
export 'src/services/bodock_external_browser_launcher.dart';
export 'src/services/bodock_safe_prefs.dart';
export 'src/runtime/bodock_web_widget_bridge_helpers.dart';
export 'src/standalone/bodock_standalone_policy.dart';
export 'src/standalone/bodock_host_api.dart';
export 'src/standalone/bodock_kernel_host_api.dart';
export 'src/standalone/bodock_standalone_host_api.dart';
export 'src/standalone/bodock_standalone_package.dart';
export 'src/standalone/bodock_bdm_package_reader.dart';
export 'src/standalone/bodock_standalone_runtime.dart';
export 'src/standalone/bodock_standalone_file_stub.dart'
    if (dart.library.io) 'src/standalone/bodock_standalone_file_io.dart'
    show
        bodockPickStandaloneBdmFile,
        bodockBuildStandaloneFilePickerCommand,
        bodockDiscoverBundledBdm;
export 'src/standalone/bodock_standalone_app.dart';
