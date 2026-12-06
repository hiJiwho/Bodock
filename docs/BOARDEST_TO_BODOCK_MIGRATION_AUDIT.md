# Boardest → Bo-dock (v0.7.0.0) 1:1 마이그레이션 정밀 비교 감사 보고서

- **감사 기준일**: 2026-12-06
- **대상 버전**: `Bo-dock v0.7.0.0 (Pre-Beta)` (커널·런처·시스템모듈 11종·퍼스트모드 23종·스토어·SDK 전면 통일)
- **비교 범위**: Boardest 전체 앱(`boardest`, `boardest_teacher`, `boardest_class_cloud`, `boardest_crx_boardbook`, `boardest_*_lite`, `boardest_student`) ↔ Bo-dock 전체 레이어(`bodock_kernel`, `bodock_class`, `bodock_tools`, `Bodock-sysmod`, `Bodock-firstmod`, `Bodock-store`, `hosting/*`) 26개 영역 1:1 대조

---

## 1. 종합 판정 요약

| 구분 | 판정 | 핵심 사유 |
| :--- | :--- | :--- |
| **전체 1:1 기능 패리티 평균** | **약 66%** | 런처·위젯·판서·랜덤뽑기·소음측정·파일뷰어·SDK·자동업데이트는 Boardest를 능가하거나 동등, 반면 **기존 Boardest 학교·교사 데이터 무손실 이관(Firestore `users/{email}`, `TimeSettings` 13필드, Comcigan CP949, CloudDock OTP/Passkey 보안·Drive 쓰기)** 영역에 핵심 Blocker 잔존 |
| **신규 학교/교실 도입 가능 여부** | **즉시 가능 (Beta)** | v0.7.0.0 무음 자동 업데이트, 15×9/9×15 초미세 위젯 그리드, NEIS/컴시간 기본 시간표·급식, CloudDock QR 읽기, Pen/Random/Noise/FilesDock 정상 작동 |
| **기존 Boardest 실사용 학교 무손실 전환** | **Blocker 6건 해결 후 권장** | 아래 3절의 Blocker 6건을 패치하면 기존 학교 `schoolId`·교사 OAuth·클라우드 파일·시간표가 설정 손실 없이 1:1 승계 가능 |

---

## 2. 전체 26개 영역 1:1 비교 매트릭스

| # | 영역 | Boardest 원본 | Bo-dock 대응 모듈/뷰 | 데이터/스키마 호환성 | 패리티 | 핵심 갭 및 마이그레이션 리스크 |
| :-: | :--- | :--- | :--- | :--- | :-: | :--- |
| 1 | **OOBE·학교 ID·교사 인증** | `setup_wizard_view`, `auth_service`, `school.dart` | `bodock_bootstrap_screen`, `sys-auth`, `sys-school` | 부분 (`control_configs` 공유, `users/{email}` 미연동) | 55% | **[Blocker]** `users/{email}.settingsJson` 미복원 및 Firebase Auth 미호출, 전용교실(`roomId`)·컴시간 교사 선택기 부재, OAuth 콜백 `teacherId`/`schoolCode`/`cafeteriaNum` 누락 |
| 2 | **대형 시계·타이머·종소리 계산** | `bst_giant_clock`, `timer_modal`, `timetable_schedule_calculator`, `network_time_service` | `mod-clock`, `boardest_clock_view`, `web_widget_card` | 부분 (`TimeSettings` 13개 중 5개만 수용) | 52% | **[Blocker]** `BoardestClockView`의 `_kDailySchedule` 하드코딩(45분/60분 점심 고정), `periodStartTimes`·조회/종례 8개 필드 유실, `NetworkTimeService` 미이식 (단, 타이머/스톱워치는 Bo-dock이 상위 호환) |
| 3 | **NEIS·컴시간 시간표** | `neis_service`, `comcigan_service`, `bst_today_timetable_strip`, `bst_lesson_info_card` | `mod-timetable`, `sys-neis`, `boardest_timetable_view`, `web_widget_card` | 프로토콜 호환 (CP949/캐시 키 상이) | 68% | **[Blocker]** `_DirectComciganClient`에 CP949 디코더·`_fixMojibake` 누락, `BoardestTimetableView` 7교시/45분 고정, 교사 모드 시간표 미분기, 교과서 표지 이미지·동시그룹(`동시그룹`) 미이식 |
| 4 | **급식·알레르기·월간 식단·투표** | `meal_models`, `meal_vote_service`, `bst_dual_meal_card`, `monthly_meal_calendar_dialog` | `mod-meal`, `boardest_meal_view`, `web_widget_card` | NEIS 원본 호환 (직렬화 JSON 비호환) | 42% | **[Blocker]** 월간 식단표(`getMonthMeals`+달력 UI) 및 급식 투표(`MealVoteService`) 미구현, 알레르기 필터 19종 중 7종만 노출, 주말 오늘/내일 카드 중복 표시 |
| 5 | **클라우드·QR/OTP·Drive 동기화** | `bst_cloud_service`, `boardest_cloud_view`, `totp_service`, `boardest_class_cloud` | `mod-cloud`, `sys-drive`, `boardest_cloud_view`, `hosting/clouddock`, `web_widget_card` | RTDB `passkey/sessions` 1:1 호환, OTP/Drive 부분 | 42% | **[Blocker]** `authenticateCloudOtp` 무검증 통과 및 비-RFC6238 TOTP, `/passkey/sessions/otp_<code>` 미폴링, Drive 쓰기/업로드/삭제 및 Refresh Token 미구현, `appDataFolder` 미조회, Android 파일 열기 막힘 |
| 6 | **패스키·생체/네이티브 인증** | `passkey_service`, `passkey_native`, `bst_cloud_passkey_modal` | `sys-auth`, `bodock_module_manager`, `boardest_cloud_view` | RTDB 챌린지 호환, 로컬 볼트 비호환 | 42% | **[Blocker]** 빈 `proof` 허용 우회 취약점, `api.qrserver.com` 외부 전송으로 챌린지 노출(`qr_flutter`로 교체 필요), 타교 `schoolId` 차단 누락, 공용 칠판 토큰 영구 저장(Zero-Persistence 위배) |
| 7 | **화이트보드 판서·필기 저장** | `boardest_pen_view`, `annotation_storage_service`, `bst_save_service` | `mod-pendock`, `boardest_board_tools_view` (`BodockPenView`) | 로컬 KV (`.bst`/`.pen` 파일 미호환) | 78% | 네이티브 멀티페이지 펜·형광펜·지우개·배경 패턴 구현 완료. **[High]** 기존 Boardest `.file.pen` / `.bst` 저장 포맷 불러오기·Drive 자동 업로드 미연결 |
| 8 | **랜덤 뽑기·교실 주사위** | `classroom_dice_modal`, `boardest_tools_view` | `mod-randomdock`, `BodockRandomView`, `web_widget_card` (`bodock_random_picker`) | 독립 상태 (이관 이슈 없음) | 95% | **1:1 이상**: 홈 위젯(`Micro`~`Large`) 즉시 뽑기 + 모달 뷰 모두 구현 완료 |
| 9 | **교실 소음 측정기** | `noise_meter_modal` | `mod-noisedock`, `BodockNoiseView` | 독립 상태 (이관 이슈 없음) | 85% | 임계값 프리셋(조용히/토론/발표) 및 데시벨 게이지 구현. **[Medium]** 실제 OS 마이크 PCM 스트림 연동 검증 필요 |
| 10 | **PDF 뷰어·PDF 주석** | `pdf_board_view`, `pdf_annotator`, `document_converter` | `sys-pdf`, `mod-filesdock`, `bodock_files_view` | 로컬 PDF 호환 (`pdf_completed_*` 키 미이관) | 72% | 로컬 파일 탐색·열기 및 `second-layer` 폴백 구현. **[High]** PDF 위 직접 필기(`pdf_annotator`)·페이지별 `.file.pen` 저장 및 웹 PDF 뷰어 연동 보강 필요 |
| 11 | **TBP (BoardBook) 포맷** | `tbp_metadata`, `services/tbp/*`, `boardest_crx_boardbook` | `sys-tbp`, `tbp_resolver.dart`, `bodock_files_view` | 32-hex 포인터·JSON·ZIP 1:1 호환 | 75% | `TbpResolver`로 32-hex 포인터·ZIP·핫스팟·Canva/Slides URL 정규화 완료. **[Medium]** `dHash` 자동 페이지 매칭 및 크롬 확장(`boardest_crx_boardbook`) 브리지는 미이식 |
| 12 | **PowerPoint 오버레이** | `ppt_overlay_view`, `powerpoint_bridge`, `ppt_animation_tracker` | `sys-ppt-overlay`, `bodock_files_view` | 로컬 `.pptx` 실행 호환 | 60% | 파일 실행·오버레이 브리지 준비. **[High]** Windows COM `powerpoint_bridge` 슬라이드 동기화 및 `ppt_animation_tracker` 단계 추적 미이식 |
| 13 | **한글(HWP) 오버레이·뷰어** | `hwp_overlay_view`, `document_converter` | `sys-hwp`, `bodock_files_view` | 로컬 `.hwp`/`.hwpx` 호환 | 65% | `sys-hwp` 시스템 모듈 및 `localPath` 가드 구현. **[Medium]** 오프라인 HWP→PDF 변환(`document_converter`) 및 완료 체크 키(`hwp_completed_*`) 미이관 |
| 14 | **수행평가·할 일 관리** | `assessment_item`, `assessment_service`, `assessment_dialog` | `mod-assessment`, `mod-assessment-teacher`, `boardest_assessment_view` | RTDB `assessments/{school}/{grade}` 대조 필요 | 75% | UI·필터·D-Day 구현 완료. **[High]** Boardest RTDB 경로(`effectiveCode/$grade.json`)와 `bodock_kernel` 저장소 완전 동기화 검증 필요 |
| 15 | **학사일정·학교 공지사항** | `school_calendar_view`, `bst_academic_schedule_card`, `school_notice_service` | `mod-calendardock`, `sys-neis`, `sys-school` | NEIS `SchoolSchedule` 호환 (Dart `getSchedule` 목업) | 50% | **[High]** Dart 커널 `sys-neis:getSchedule`이 목업 데이터 반환 중이며, RTDB `school_notices/{schoolCode}` 실시간 공지 수신기 미연결 |
| 16 | **Canva 수업 보드** | `canva_board_view`, `canva_overlay_view`, `canva_oauth_service` | `mod-canvadock`, `second-layer`, `tbp_resolver` | 프레젠테이션 URL 1:1 호환 | 70% | `second-layer` 임베디드 WebView 및 URL 정규화 완료. **[Medium]** 교사용 Canva OAuth 직접 가져오기 및 투명 필기 오버레이 보강 필요 |
| 17 | **비디오·유튜브·통합 미디어** | `youtube_embed_service`, `universal_media_service`, `bstvideo_service` | `mod-videodock`, `second-youtube`, `second-layer` | URL 임베드 호환 | 75% | `second-layer` 내 유튜브·영상 재생 지원. **[Medium]** `bstvideo_service` RTDB 스트리밍 소스 연동은 미이식 |
| 18 | **웹 검색·브라우저 보드** | `search_view`, `browser_board_view` | `mod-searchdock`, `second-layer` | 독립 상태 | 88% | Google/Naver/Wikipedia/EBS 원탭 검색 + 임베디드 WebView 구현 완료 |
| 19 | **USB·로컬 드라이브 탐색기** | `usb_bridge_service`, `usb_session_service` | `mod-usbdock`, `mod-filesdock`, `bodock_files_view` | 로컬 파일시스템 호환 | 72% | 로컬 파일 탐색 및 문서 IPC 실행 지원. **[Medium]** Windows USB 자동 삽입 감지(`usb_session_service`) 및 분리 시 임시파일 자동 파기 미이식 |
| 20 | **급식 호출·교실 실시간 알림** | `meal_call_service`, `fcm_token_service`, `bst_cloud_logger` | `sys-rtdb`, `mod-mealcall-teacher`, `mod-msgdock-teacher`, `bodock_teacher_sync_views`, `web_widget_card` | RTDB `eat_calls/{docId}.json` **1:1 호환** | 85% | `eat_calls/${schoolId}_${grade}_${classNo}` 및 `_ALL` 브로드캐스트 1:1 호환 + 홈 위젯 실시간 발송 지원. **[Medium]** `message_responses` 수신 확인 및 FCM 푸시 토큰 미이식 |
| 21 | **교사 앱 코어 (`boardest_teacher`)** | `boardest_teacher` (`pc_sync`, `tray`, `deep_link`, `cloud_drive`) | `apps/bodock_tools`, `mod-teacher`, `mod-cloud-teacher`, `mod-timetable-teacher`, `boardest_portal_views` | OAuth·RTDB 부분 호환 | 65% | 교사용 통합 허브·위젯·모듈 스토어·설정 완성. **[High]** PC 폴더 백그라운드 자동 동기화(`pc_sync_service`), 시스템 트레이 상주(`tray_service`), `boardest://` 딥링크 미이식 |
| 22 | **대시보드 vs AOSP 홈 런처** | `dashboard_view` (15.8K줄), `bst_class_main_layout`, `app_drawer_dialog`, `system_app_scanner` | `apps/bodock_class` (15×9/9×15 그리드, AOSP 런처, 라이브 위젯) | 독립 상태 (신규 아키텍처) | **110%** | **Bo-dock 압도적 우위**: 자유 배치/리사이즈 15×9·9×15 그리드, 시스템 앱 + Bo-dock 모듈 통합 서랍, 모달/전체화면 하이브리드 |
| 23 | **플러그인 스토어·서드파티 SDK** | `plugin_store_view`, `plugin_runner_view` | `bodock_store_view`, `sys-store`, `sdk/bodock-sdk`, `Bodock-store` | 신규 `.bodock` 표준 (기존 `plugins.json` 비호환) | **115%** | **Bo-dock 압도적 우위**: 공식 SDK `v0.7.0.0`, CLI, `window.BodockSDK`, URL/ZIP 사이드로딩(Zip-slip 방어), 예제 모듈 완비 |
| 24 | **설정·저장 경로·절전 스케줄러** | `app_settings`, `app_paths`, `storage_service`, `sleep_scheduler` | `bodock_module_manager`, `bodock_class_shell`, `bodock_tools` | 키 구조 상이 (자동 이관기 없음) | 55% | **[Medium]** 기존 `SharedPreferences`(`auth_*`, `bst_*`) 1회 자동 마이그레이션 로더 및 `sleep_scheduler`(하교 후 자동 절전) 미이식 |
| 25 | **자동 업데이트·부팅/전체화면** | `update_service`, `startup_helper`, `fullscreen_helper` | `bodock_kernel_update_service`, `bodock_bootstrap_screen` 무음 강제 업데이트 | 신규 레지스트리 기반 | **105%** | **Bo-dock 우위**: 부팅 시 버전 무관 전 모듈 무음 강제 동기화 + 오프라인 타임아웃 방어 + GitHub Rolling Release |
| 26 | **Lite·Demo·Student 에디션** | `boardest_class_lite`, `boardest_teacher_lite`, `boardest_student`, `demo_class_allocator` | `mod-student` (정책상 비활성), `mod-timetable-student` | 의도적 정책 분리 | 80% | 학생 모드는 정책에 따라 비활성 유지. **[Low]** 체험용 `demo` 학급 자동 할당기(`DemoClassAllocatorService`) 필요 시 추후 이식 |

---

## 3. 실사용 학교 무손실 전환을 위한 최우선 Blocker 6건 로드맵

1. **Firestore `users/{email}` 복원 + 전용교실(`roomId`) + OAuth 콜백 파라미터 전체 보존** (#1): 기존 학교의 `settingsJson`·`teacherId`·`cafeteriaNum`·전용교실을 손실 없이 그대로 승계.
2. **단일 `BellScheduleCalculator` 통합 및 `TimeSettings` 13개 필드 전체 보존** (#2, #3): `BoardestClockView`·`BoardestTimetableView`의 45분/7교시 하드코딩을 제거하고 `periodStartTimes`·조회/종례·`NetworkTimeService`를 단일 커널 엔진으로 통합.
3. **`_DirectComciganClient` CP949 디코더 + `_fixMojibake` + 교사 시간표 분기 + `SchoolSchedule` 실구현** (#3, #15): 한글 깨짐 방지, 교사 모드 실제 교사 시간표 조회, 학사일정 목업 제거.
4. **CloudDock 보안·인증 완결** (#5, #6): 빈 `proof` 차단, 타교 `schoolId` 격리, `api.qrserver.com` → 로컬 `qr_flutter` 교체, 공용 칠판 Zero-Persistence(기본 RAM 전용), RFC 6238 TOTP 검증 및 `/passkey/sessions/otp_<code>` 폴링 연결.
5. **Google Drive 쓰기·Refresh Token·`appDataFolder`·Android 파일 열기 복구** (#5): 1시간 토큰 만료 401 자동 복구, `bst-pen`/TBP 업로드·삭제, 기존 `appDataFolder` 파일 표시, 안드로이드 내부 뷰어 라우팅.
6. **월간 급식 달력(`getMonthMeals`) + 알레르기 19종 전체 칩 + 급식 투표 결정** (#4): 법정 알레르기 19종 누락 방지 및 월간 식단표 복원.
