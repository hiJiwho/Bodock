/// Bo-dock Layer 0 Microkernel public barrel exports:
/// - Bo-dock Design System, Colors, Branded Plugin Logos ([BodockColors], [BodockPluginLogo])
/// - Module models, syscalls, hot-swap manager, Boardest/NEIS/Comcigan & Teacher OAuth
/// - Windows proxy/UA [BodockHttpOverrides] & [installBodockHttpOverrides]
/// - L0 Kernel Auto-Updater ([BodockKernelUpdateService])
/// - Services ([BellScheduleCalculator], [MealDishParser], [BodockCp949Decoder],
///   [BodockDriveWriteService], [BodockPdfAnnotatorService], [BodockPowerPointBridge],
///   [BodockDocumentConverter], [BodockTextbookCoverService],
///   [BoardestLegacyMigrationLoader], [BodockSleepScheduler])
/// - Local QR View ([BodockLocalQrView])
/// - RFW view, Module Launcher (+ Floating Widget Mode), Store UI, and Bootstrap OOBE screen
/// - Native Dock Views (PenDock, RandomDock, NoiseDock, FilesDock, CloudDock, ClockDock, TimetableDock, EatDock, TaskDock, TeacherDock, StudentDock)
library;

export 'src/theme/bodock_design_system.dart';
export 'src/models/bodock_module.dart';
export 'src/syscalls/bodock_syscalls.dart';
export 'src/runtime/bodock_module_manager.dart';
export 'src/runtime/bodock_kernel_update_service.dart';
export 'src/runtime/bodock_rfw_view.dart';
export 'src/services/bell_schedule_calculator.dart';
export 'src/services/meal_dish_parser.dart';
export 'src/services/cp949_decoder.dart';
export 'src/services/drive_write_service.dart';
export 'src/services/document_tools_service.dart';
export 'src/services/boardest_migration_loader.dart';
export 'src/services/sleep_scheduler_service.dart';
export 'src/ui/bodock_store_view.dart';
export 'src/ui/bodock_bootstrap_screen.dart';
export 'src/ui/bodock_local_qr_view.dart';
export 'src/boardest_ui/boardest_board_tools_view.dart';
export 'src/boardest_ui/bodock_files_view.dart';
export 'src/boardest_ui/boardest_cloud_view.dart';
export 'src/boardest_ui/boardest_clock_view.dart';
export 'src/boardest_ui/boardest_timetable_view.dart';
export 'src/boardest_ui/boardest_meal_view.dart';
export 'src/boardest_ui/boardest_assessment_view.dart';
export 'src/boardest_ui/boardest_portal_views.dart';
export 'src/boardest_ui/bodock_teacher_sync_views.dart';
export 'src/boardest_ui/bodock_module_launcher.dart';
export 'src/boardest_ui/tbp_resolver.dart';
export 'src/services/teacher_parity_service.dart';
export 'src/boardest_ui/bodock_teacher_parity_panels.dart';
export 'src/evc/bodock_bdm_spec.dart';
export 'src/evc/bodock_module_crypto.dart';
export 'src/evc/bodock_ab_slot_store.dart';
export 'src/evc/bodock_root_bridge.dart';
export 'src/evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) 'src/evc/bodock_evc_runtime_web.dart';
export 'src/evc/bodock_native_pen_engine.dart';
export 'src/evc/bodock_native_webview.dart';
export 'src/boardest_ui/bodock_class_tools_modal.dart';
export 'src/boardest_ui/bodock_split_board_panel.dart';
export 'src/boardest_ui/bodock_period_time_editor.dart';
