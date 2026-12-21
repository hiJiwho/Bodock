# 트랙 M~R 통합 회귀 스윕 및 경계면·보안 규칙 점검 보고서 (Track S)

- **기준 커밋**: `main` (`70709a99`, PR #133 머지 직후)
- **점검 범위**: `packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_teacher_web`, `apps/boteach`, `database.rules.json`, `hosting/bodock/join/index.html`, `.github/workflows/build.yml`
- **불변 원칙 확인**:
  - `apps/bodock_tools`: 미수정 유지
  - `hiJiwho/Codock`: 미수정 및 스토어 분리(`registry.json` 내 Codock 항목 0건) 유지
  - TBP 뷰어: 데스크톱 앱 전용 유지(웹 차단 안내 유지)

## 1. 발견 및 수정된 경계면 결함 (S-1 ~ S-3)

### S-1. 전체 테스트 스위트 기준선 & 정적 분석
- **CI 전 패키지 확장 (`.github/workflows/build.yml`)**: `analyze` 잡에 `apps/bodock_teacher_web`, `apps/boteach` 정적 분석과 4개 패키지(`bodock_kernel`, `bodock_class`, `bodock_teacher_web`, `boteach`) 전체 `flutter test` 실행을 추가해 100% 테스트 기준선을 상시 검증합니다.
- **불필요 임포트 제거**: `packages/bodock_kernel/lib/src/ui/bodock_bootstrap_host.dart`, `bodock_oobe_fallback.dart`, `test/bodock_097_batch2_fixes_test.dart`의 `unnecessary_import` 정리.
- **시간·뷰포트 의존 테스트 안정화**:
  - `apps/bodock_class/test/taskdock_home_and_student_sync_test.dart`: `DateTime.now().millisecondsSinceEpoch`를 고정 타임스탬프(`2026-12-21 09:00`)로 교체.
  - `apps/bodock_class/test/bodock_prerelease_ui_regression_test.dart`, `apps/boteach/test/boteach_app_test.dart`: 누락된 `addTearDown(tester.view.resetDevicePixelRatio)` 추가.
  - `packages/bodock_kernel/test/bodock_classroom_alert_confirm_test.dart`: 구 테스트 설명 `"PUTs message_responses"` → `"PATCHes message_responses"` 정정.

### S-2(a). 저사양 모드 × 실시간 동기화
- **SSE 재시도 카운터 영구 소진 결함 (`bodock_module_manager.dart`)**: `startClassTasksSse()`와 `startClassroomAlertSse()`가 HTTP `200` 연결 성공 시에도 `_classTasksSseRetryCount` / `_classroomSseRetryCount`를 초기화하지 않아 일시적 단절이 10회 누적되면 SSE가 영구 중단되고 저사양 모드 20초 폴링으로만 떨어지던 문제를 수정했습니다.
- **`eat_calls` 부분 PATCH SSE 누락 (`bodock_module_manager.dart`)**: `startClassroomAlertSse()`에서 `/called`·`/cancelled` 외 부분 `put`/`patch` 이벤트(`/message`, `/lastNote`) 수신 시 즉시 `_pollClassroomAlerts()`를 호출하도록 폴백을 추가했습니다.
- **`setLowSpecMode` 타이머 재설정 순서 (`bodock_module_manager.dart`)**: `await prefs.setBool(...)` 이전 동기 구간에서 타이머 재설정 및 `notifyListeners()`를 수행하고, 빠른 연속 토글 시 오래된 비동기 쓰기가 덮어쓰지 않도록 가드했습니다.
- **`HomeSettingsScreen.didUpdateWidget` 동기화 (`apps/bodock_class/lib/screens/home_settings_screen.dart`)**: 상위 위젯에서 `lowSpecMode` 변경 시 로컬 `_lowSpecMode`가 갱신되도록 보완했습니다.

### S-2(b). 학생 무가입 참여 세션 (`class_sessions` · `class_session_codes`)
- **교사 웹 `authToken` 미전달 결함 (`apps/bodock_teacher_web/lib/widgets/student_join_session_dialog.dart`)**: 6개 서비스 호출(`createSession`, `fetchSession`, `updatePrompt`, `regenerateCode`, `resetResponses`, `endSession`) 모두에 `authToken: widget.session.activeRtdbAuthToken`을 전달하도록 수정했습니다(배포 규칙에서 HTTP 401 실패 방지).
- **비인증 학생 코드 조회 401 결함 (`bodock_class_session_service.dart`)**: `fetchSessionByCode()`가 `authToken` 없이 `class_sessions/$school/$class` 부모 노드(`.read: auth != null`)를 직접 읽던 문제를 수정해 공개 노드(`meta`, `active_question`)만 개별 조회하도록 변경하고, `status == 'active'` 및 4시간 TTL(`expiresAt`) 만료 여부를 검증합니다.
- **고아 참여 코드 누수 방지 (`bodock_class_session_service.dart`)**: `createSession()` 실행 시 기존 `meta/joinCode`가 있으면 `class_session_codes/$oldCode`를 먼저 삭제하고, `expiresAt`(4시간) 및 선택적 `teacherUid`를 함께 기록합니다.
- **종료 후 학생 UI 입력 차단 (`hosting/bodock/join/index.html`)**: `pollSession()`에서 세션 종료 감지 시 `state.ended = true`로 전환하고 선택지 버튼·단답형 폼·손들기 버튼을 비활성화하며, `submitAnswer()`/`toggleHandRaise()` 진입 시 즉시 차단합니다.

### S-2(c). MemoDock 네이티브 위젯 × 루틴 프리셋 × 백업 내보내기
- **백업 누락 수정 (`bodock_backup_export_service.dart`)**: `bodock_kv_mod-memo_notes_v1`을 `allowedKeys`에 추가하고 `sections['messages_and_notes']`에 포함했습니다.
- **홈 위젯 실시간 갱신 (`bodock_memo_panel.dart`)**: `_BodockMemoHomeWidgetState`가 `widget.manager.syscalls.kvChanges`를 구독(`didUpdateWidget`·`dispose` 정리 포함)하여 메모 추가·수정·고정·삭제 시 홈 위젯이 즉시 반영됩니다.
- **홈 위젯 탭 실행 (`bodock_memo_panel.dart`)**: `BodockMemoHomeWidget`에 `InkWell`을 추가해 탭 시 `syscalls.openModule('memo')`로 MemoDock이 열립니다.

### S-2(d). Ack PATCH × 구버전 호환 × 다중 교실 확인
- **다중 형식 중복 카운트 방지 (`apps/bodock_teacher_web/lib/models/teacher_console_models.dart`)**: `MessageAckEntry.parseFromRtdb`가 `1_1`, `1-1`, `1학년 1반`을 단일 키 `'1-1'`로 정규화해 동일 교실 중복 집계를 방지합니다.
- **하이브리드 레코드 타교 누출 방지 (`teacher_console_models.dart`)**: `byClass`가 존재하지만 `expectedSchoolCode` 필터로 모두 제외된 경우 최상위 평면 필드로 잘못 폴백하지 않도록 수정했습니다.
- **구버전 평면 필드 호환 (`teacher_console_models.dart`)**: `respondedAt` 외 `acknowledgedAt`, `timestamp` 및 `classKey` 별칭을 지원합니다.
- **Ack UI diff 보완 (`message_screen.dart`)**: 폴링 변경 감지 조건에 `responseText`, `responderName`을 추가했습니다.
- **RTDB 금지 문자 정제 (`bodock_module_manager.dart`)**: `respondToClassroomAlert`에서 `respKey`·`classLabel`의 `. # $ [ ] /`를 `_`로 치환해 RTDB 400 오류를 방지합니다.

### S-2(e) & S-2(f). OOBE STEP 3 · 로그인 콜백 · 패키지 간 계약 정합성
- **OOBE STEP 3 키보드 Enter 가로채기 제거 (`bodock_oobe_fallback.dart`)**: 버튼 행 전체의 `CallbackShortcuts(Enter)`를 제거해 `이전`/`건너뛰기`/`설치하고 시작` 중 포커스된 버튼이 정상 동작하도록 수정했습니다.
- **OAuth 콜백 URL 정리 (`bodock_web_platform_web.dart`)**: `oauthKeys`에 `'isHomeroom'`을 추가해 리다이렉트 URL 파라미터가 완전히 제거됩니다.
- **모듈 ID 별칭 정합성 (`bodock_bdm_spec.dart`)**: `BodockModuleIds.legacyToCanonical`에 `msgdock`, `classmsg`, `msg`, `clockdock`, `noisedock`, `randomdock`, `calendardock`, `searchdock`, `videodock`, `calcdock`, `board-tools`를 추가하고, `firstPartyModules`에 `class-msg`, `meal-call`을 등록했습니다.

### S-3. RTDB 보안 규칙 최소 권한 및 악용 방지 (`database.rules.json`)
기존 22개 경로 + Track O 2개 경로(총 24개 최상위 경로)를 모두 보존하면서 아래 6개 핵심 경로를 강화했습니다(`docs/RTDB_RULES_DEPLOYMENT.md` §3 동기화 완료).

| 경로 | 보강 내용 |
| --- | --- |
| `class_session_codes/$join_code` | 루트 `.read` 미지정(열거 차단), 6자리 숫자 정규식(`/^[0-9]{6}$/`), `teacherUid == auth.uid` 소유자 가드, 길이 제한(`schoolCode<=48`, `classKey<=48`, `sessionId<=128`), 상태 enum(`active`/`ended`), `expiresAt` 숫자 검증, `$other: false` |
| `class_sessions/$school/$class_id` | 교사 쓰기 `teacherUid == auth.uid` 소유자 가드, `meta`·`active_question` 길이·enum(`ox`/`choice`/`short_answer`/`hand_raise`)·`$other: false`, 학생 `participants`/`responses`는 `meta/status == 'active'` 동안만 쓰기 허용(종료 후 차단) 및 `nickname >= 1 && <= 24`, `answer >= 1 && <= 200`, `$other: false` |
| `message_responses/$resp_key` & `byClass/$class_key` | 기존 5개 클라이언트 필드 + `responderName` 길이/타입 검증(`response<=64`, `responseText<=500`, `classLabel<=32`, `schoolCode<=48`), `$other: false` |
| `class_tasks/$school/$class_id` | `schoolCode<=48`, `classId<=48`, `updatedBy<=64`, `tombstones/$task_id` 숫자 검증, `$class_id` 레벨 `$other: false` |
| `messages/$school/$class_id/latest` | `schoolCode == $school` 바인딩 및 `title<=200`, `body<=1000`, `message<=1000`, `sender`/`from<=64`, `priority<=16` 길이 제한 |
| `eat_calls/$doc_id` | 기존 `auth != null &&` 쓰기 규칙 보존 + `schoolCode<=48`, `schoolName<=80`, `mealMessage<=500`, `message<=500`, `sender`/`calledBy`/`cancelledBy<=64` 길이 제한 |

## 2. 실기 재검증 체크리스트

### Windows 데스크톱 (`bodock_class`)
- [ ] 작업표시줄 클릭 후 창 복귀 시 첫 클릭·키보드 입력이 즉시 반응하는지 확인
- [ ] 설정에서 저사양 모드 ON/OFF 전환 후 급식 호출·수행평가 SSE 실시간 수신 및 20초 폴백 동작 확인
- [ ] MemoDock 홈 위젯 탭 → MemoDock 열기 → 메모 작성/고정 후 홈 위젯 즉시 갱신 확인
- [ ] 루틴 프리셋 적용 → 되돌리기 후 MemoDock 메모 데이터·홈 위젯 배치 일관성 확인
- [ ] 데이터 백업 내보내기(JSON/CSV) 결과에 MemoDock 메모(`bodock_kv_mod-memo_notes_v1`) 포함 및 토큰 미포함 확인
- [ ] TBP 뷰어 로컬 패키지 열기·페이지 이동·닫기 정상 동작 확인

### 웹 교실 런처 (`bodock.web.app` / `fast.bodock.753210.xyz`)
- [ ] TBP 뷰어 진입 시 데스크톱 전용 차단 안내가 유지되는지 확인
- [ ] OOBE STEP 3에서 `Tab` 이동 후 `이전` / `건너뛰기` 버튼에 포커스를 두고 `Enter` 입력 시 해당 버튼이 실행되는지 확인
- [ ] Google 로그인 후 리다이렉트 URL에서 `token`, `idToken`, `isHomeroom` 파라미터가 주소창에서 제거되는지 확인

### 교사 웹 (`bodock-teacher.web.app`) & 학생 모바일 (`/join/`)
- [ ] Firebase RTDB 규칙 배포(`firebase deploy --only database`) 후 교사 웹에서 학생 참여 세션 생성 → 6자리 코드·QR 표시 → 질문 변경 → 코드 재발급 → 응답 초기화 → 세션 종료가 401 없이 완료되는지 확인
- [ ] 학생 모바일 브라우저(비로그인)에서 6자리 코드 입력 및 QR 스캔 입장 → O/X·객관식·단답형 응답 및 손들기 실시간 반영 확인
- [ ] 교사가 코드 재발급 또는 새 세션 생성 후 이전 6자리 코드 입장 차단 확인
- [ ] 교사가 세션 종료 후 학생 화면의 선택지·단답형·손들기 버튼이 비활성화되고 추가 응답이 차단되는지 확인
- [ ] 교사 웹 쪽지 발송 후 2개 이상 교실에서 확인 버튼 클릭 시 `확인 N개 교실` 카운트·교실 칩이 중복 없이 표시되는지 확인
- [ ] 백업 내보내기 다이얼로그에서 JSON 및 CSV 모두 인증 토큰이 제외되는지 확인

### Android / macOS (`bodock_class`)
- [ ] Android APK 설치 후 오프라인 진입·재연결 시 캐시 배지 표시 및 자동 재동기화 확인
- [ ] macOS 번들 실행 후 모듈 스토어 검색·설치 및 Bo-dock 스토어에 Codock 미노출 확인
### S-1 후속 CI 안정화 보강 (PR #135)
- `apps/bodock_teacher_web/lib/screens/dashboard_screen.dart:256`: `bodock_domains_guard_test.dart`가 감지한 하드코딩 도메인 리터럴(`login.bodock.753210.xyz`)을 `Uri.parse(BodockDomains.loginPortalFallbackUrl).host`로 중앙화.
- `packages/bodock_kernel/test/bodock_low_spec_and_clock_stability_test.dart`: `testWidgets` FakeAsync 존에서 `manager.initialize()` 직접 호출로 발생하던 `path_provider` MethodChannel 10분 교착을 `tester.runAsync(() => manager.initialize())` 및 표준 `days` 주간 그리드 구조로 수정.
- `packages/bodock_kernel/test/bodock_track_o_p1_features_test.dart`: `_FakeRtdb.buildClient({List<String>? requestLog})` 파라미터를 추가해 이중 `MockClient` 래핑으로 인한 `Can't finalize a finalized Request` 오류 제거.
- `.github/workflows/build.yml`: 전 패키지 `flutter test` 실행에 `--timeout 90s`를 적용해 교착 시 조기 감지.
- `apps/bodock_teacher_web/test/bidirectional_sync_regression_test.dart`: 한글 `responseText`가 포함된 `MockClient` 응답이 `http.Response` 기본 Latin-1 인코딩으로 예외를 발생시키던 문제를 `http.Response.bytes(utf8.encode(...), headers: {'content-type': 'application/json; charset=utf-8'})`로 수정 (PR #136).
