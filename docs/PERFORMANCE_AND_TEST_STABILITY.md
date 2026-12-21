# Bo-dock 저사양·성능 모드, 오프라인 캐시 표시 및 테스트 안정화 규약

## 1. 저사양 / 성능 모드 (`lowSpecMode`)

### 영속화 및 상태 전파
- **저장 키**: `SharedPreferences` boolean 키 `bodock_low_spec_mode_v1` (기본값 `false`).
- **관리자 API**: `BodockModuleManager.lowSpecMode` / `setLowSpecMode(bool enabled)`.
  - 메인 창(`loadLocalState`)과 서브 창(`loadLocalStateForSubWindow`) 모두 동일한 설정을 복원합니다.
- **UI 설정 진입점**:
  - Bo-dock 통합 설정(`시스템 · 업데이트` → `Key('bodock_settings_low_spec_mode_toggle')`)
  - 홈 화면 설정(`HomeSettingsScreen` → `Key('pref_low_spec_mode')`)
- **모션·애니메이션 일괄 연동**:
  - `BodockClassShell` 루트가 `BodockLowSpecScope(enabled: _manager.lowSpecMode, ...)`로 감싸져 있습니다.
  - `bodockDisableAnimationsOf(context)`는 `(MediaQuery.maybeDisableAnimationsOf(context) ?? false) || bodockLowSpecModeOf(context)`를 반환합니다.
  - 따라서 `bodockMotionDuration`, `bodockSheetAnimationStyle`, `bodockGoToPage`, `bodockScrollToOffset` 등 기존 모션 최소화 규칙이 자동으로 저사양 모드와 일관되게 동작합니다.

### 성능 최적화 범위와 핵심 기능 보존 원칙
| 항목 | 일반 모드 | 저사양 / 성능 모드 | 핵심 기능 영향 |
| :--- | :--- | :--- | :--- |
| 위젯 카드 글래스 효과 | `BackdropFilter(blur 16)` + `BoxShadow(14)` + 상단 쉬인 | 플랫 불투명/반투명 컨테이너 + 보더 | 없음 (가독성·고대비 유지) |
| 홈 페이지 스와이프 | `Opacity` + `Transform.scale` | `saveLayer` 없이 즉시 렌더 | 없음 |
| 홈 `.flutter.BDM` 위젯 | 홈 그리드에서 즉시 마운트 | 경량 요약 카드 표시, 탭 시 모듈 실행 | 없음 (탭 진입 정상) |
| RTDB 폴링 백업 주기 | `6초` (`rtdbPollInterval`) | `20초` (`rtdbPollInterval`) | **SSE 실시간 스트림은 그대로 유지**되어 쪽지·급식호출·수행평가 실시간 수신 보존 |
| CloudDock / TBP | 데스크톱 앱 전용 TBP 정책 유지 | 동일 | 없음 |

## 2. 오프라인 캐시 상태 및 마지막 동기화 시각 표시

- **타임스탬프 소스**:
  - `BodockModuleManager.registryFetchedAt` (스토어 레지스트리)
  - `BodockModuleManager.todayTimetableLastSyncAt` (`bodock_cache_today_timetable_v1['updatedAt']`)
  - `BodockModuleManager.todayMealLastSyncAt` (`bodock_cache_today_meal_v1['updatedAt']`)
  - `BodockModuleManager.tomorrowMealLastSyncAt` (`bodock_cache_tomorrow_meal_v1['updatedAt']`)
  - `BodockModuleManager.lastSyncAt`: 위 캐시 중 가장 최근 동기화 시각.
- **표시 포맷**: `BodockConnectivityService.formatCacheLabel(dt)` (`캐시 데이터 · HH:MM 기준`)로 통일합니다.
- **UI 노출**:
  - 글로벌 오프라인 배지(`Key('bodock_global_offline_badge')`)가 오프라인 시 `오프라인 모드 · 캐시 데이터 · HH:MM 기준` 형태로 마지막 동기화 시각을 함께 표시하고 탭 시 즉시 연결 재확인(`connectivity.checkNow()`)을 수행합니다.

## 3. 시각 독립 테스트 안정화 규약

실행 시점(월요일 1교시 전, 자정, 주말, 공휴일, 타임존)에 따라 흔들리는 테스트를 방지하기 위해 모든 신규·수정 테스트는 아래 규약을 따릅니다.

1. **커널 모듈 뷰 (`BodockModuleView` / `BodockIntegratedModuleView`)**:
   - 시간표(`TimetableDock`), 급식(`EatDock`), 학사일정 테스트는 반드시 `initialParams: const {'nowIso': 'YYYY-MM-DDTHH:MM:SS'}`를 주입합니다.
   - 급식 모의 캐시에는 `nowIso` 날짜와 일치하는 `'ymd'` 및 `'isExactDate': true`를 함께 넣습니다.
   - 주간 시간표 과목 단언은 `다음 수업` 배너 중복 노출 영향을 받지 않도록 `find.descendant(of: find.byKey(const Key('bodock_timetable_weekly_grid')), ...)`로 스코프를 한정하거나, 시간대별(1교시 전·자정·오후·주말) 시나리오를 분리 검증합니다.
2. **교실 앱 홈/위젯 (`HomeScreen` / `WebWidgetCard`)**:
   - `HomeScreen` 테스트는 항상 `fixedClock:`을 주입합니다.
   - `WebWidgetCard` 테스트는 항상 `now:`를 주입하며, OTP 카운트다운·수행평가 정렬·급식호출 시각도 `widget.now`를 우선 사용합니다.
3. **교사 웹 (`apps/bodock_teacher_web`)**:
   - `MessageScreen` 및 `StudentJoinSessionDialog` 위젯 테스트는 폴링 타이머 누수를 막기 위해 별도 폴링 검증이 아닌 한 `pollInterval: Duration.zero`를 전달합니다.

## 4. 접근성 2차 및 200% 글자 확대 규약

- 고정 `height:` / `width:` 컨테이너에 텍스트를 넣지 않고 `ConstrainedBox(constraints: BoxConstraints(minWidth: ..., minHeight: ...))`를 사용합니다 (`TextScaler.linear(2.0)` 기준).
- 아이콘 전용 버튼(`ConsoleNumberStepper` 증감, 재연결 배너 등)은 `tooltip` 또는 `Semantics(label:, button: true)`와 최소 `40~44px` 터치 영역을 보장합니다.
- `BodockTeacherWebApp`은 `highContrastTheme: bodockThemeData(highContrast: true)`를 등록하고, `WebWidgetCard`는 `bodockHighContrastOf(context)` 시 1.8px 고대비 보더를 적용합니다.
