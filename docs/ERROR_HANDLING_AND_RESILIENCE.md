# Bo-dock 오류 처리 및 오프라인 복원력 아키텍처

이 문서는 Bo-dock(`bodock_kernel`, `apps/bodock_class`, `apps/bodock_teacher_web`, `apps/boteach`, `hosting/bodock-login`)의 네트워크 단절/복구, 토큰 만료/인증 오류 복구, 스토어 설치/업데이트 롤백, 손상 상태 복구 정책을 정의합니다.

## 1. 네트워크 단절 · 재연결 복원력 (N-1)

### 1.1 타임아웃 및 백오프 정책
- **RTDB / 외부 API 호출**: `BodockModuleManager`의 HTTP/SSE 호출과 `BodockSyscallBridge.fromStream` 응답 수집(15초)에 명시적 타임아웃을 적용해 무한 대기를 방지합니다.
- **SSE 실시간 알림 재연결**: `_connectClassroomAlertSse`는 지수 백오프(5초 → 10초 → 20초 → 40초 → 최대 60초)와 연속 실패 상한(10회)을 적용합니다. 백오프 소진 후에는 폴링 경로가 백업 역할을 유지하며, 재연결 성공 시 즉시 강제 폴링(`_pollClassroomAlerts`)을 수행해 단절 구간 누락 알림을 보충합니다.
- **오프라인 배지 및 재시도 UX**: 교실 셸(`BodockClassShell`)과 학생 홈(`StudentHome`)은 일시적 네트워크 오류 시 직전 정상 메시지·급식 호출 상태를 지우지 않고 유지하며, 오프라인 배지를 통해 수동 재확인을 제공합니다.

### 1.2 오프라인 쓰기 큐 및 데이터 보존
- **커널 RTDB 쓰기 큐(`_pendingRtdbWrites`)**:
  - HTTP `401`/`403`/`429`/`5xx` 또는 전송 예외 발생 시 쓰기 항목을 손실하지 않고 대기열에 보존합니다.
  - 동일 경로 덮어쓰기 시 인과 순서를 보장하기 위해 기존 항목을 제거하고 꼬리에 재삽입(tail-preserving dedup)합니다.
  - 큐 크기 상한(100건) 및 항목당 재시도 상한(5회)을 두며, 단일 비행(`_flushingRtdbWrites`) 가드와 `identical` 체크로 중복 전송 및 신규 쓰기 유실을 방지합니다.
- **교사 시간표 조정 · 특별실 예약 오프라인 큐(`BodockTimetableAdjustmentService`, `BodockSpecialRoomService`)**:
  - 오프라인 상태에서의 등록/삭제 실패 시 SharedPreferences 기반 대기열(`_prefPendingKey`, `_prefPendingReservations`)에 기록합니다.
  - 원격 조회(`fetchRemote`, `fetchReservationsRemote`) 수행 전 대기열을 먼저 플러시(`flushPendingRemote`, `flushPendingReservationsRemote`)하고, 미전송 항목은 원격 스냅샷 위에 병합해 로컬 변경사항이 덮어쓰이지 않도록 보호합니다.
- **외부 캐시 폴백**: NEIS 월간 급식(`_executeGetMonthMeals`)은 `forceRefresh` 실패 시 기존 캐시로 폴백하고, Drive 목록(`refreshCloudDriveFiles`)은 일시적 실패 시 `local-fallback`으로 기존 정상 목록을 덮어쓰지 않습니다.

## 2. 토큰 만료 및 인증 오류 복구 (N-2)

### 2.1 교실 히든 인증 (`BodockClassroomIdentityService` & `BodockModuleManager`)
- **오류 분류**: Firebase Auth REST 응답의 `error.message`를 파싱해 `lastAuthErrorCode`에 기록하고, `USER_DISABLED`, `INVALID_REFRESH_TOKEN`, `TOKEN_EXPIRED`, `USER_NOT_FOUND` 등 비재시도성 터미널 오류(`isNonRetryableAuthFailure`)를 판별합니다.
- **단일 비행 갱신 & 세대 가드**: 동시 다발적 `401/403` 요청이 하나의 토큰 갱신 호출을 공유하며, 계정 전환/로그아웃 시 증가하는 세대 카운터로 구 세대 응답의 상태 오염을 차단합니다.
- **터미널 오류 대응**: 비재시도성 인증 오류 발생 시 무한 재시도를 중단하고 `classroomAuthNeedsRelogin` 플래그를 활성화해 교실 셸 상단에 재연결 배너를 표시합니다.
- **앱 복귀 점검**: `BodockClassShell.didChangeAppLifecycleState(AppLifecycleState.resumed)`에서 학급 토큰 유효성을 선제 점검·갱신합니다.

### 2.2 교사용 웹 콘솔 (`TeacherSession` & `TeacherAuthRefreshCoordinator`)
- `TeacherSession.rtdbRequestWithRetry`는 `TeacherAuthRefreshCoordinator`를 통해 동시 `401/403` 요청의 토큰 갱신을 단일 비행(single-flight)으로 통합하고, 갱신된 토큰을 `activeRtdbAuthToken`으로 캐시합니다.
- 갱신이 실패하거나 재시도 요청에서도 `401/403`이 반환되면 `needsReauthListenable`을 `true`로 전환해 `TeacherConsoleShell` 상단에 세션 만료 안내 및 수동 갱신 배너를 표시합니다.
- 쪽지(`MessageScreen`)·급식 호출(`MealCallScreen`)·수행평가(`AssessmentNoticeScreen`)·Drive 삭제(`FilesArchiveScreen`)는 동기화 실패 시 입력 내용 또는 목록 상태를 보존하고 재시도 액션이 포함된 알림을 제공합니다.

### 2.3 로그인 포털 (`hosting/bodock-login/index.html`)
- `redirect` 오리진 화이트리스트 검증(`753210.xyz`, `*.753210.xyz`, `localhost`, `127.0.0.1`, `*.web.app`, `*.firebaseapp.com`)으로 `postMessage` 와일드카드(`'*'`) 및 `javascript:` 리다이렉트를 차단합니다.
- 로컬 데스크톱 콜백 포트 범위(`1..65535`) 검증, `AbortController` 8초 타임아웃, 팝업 차단/취소/네트워크 오류별 사용자 안내, 클립보드 복사 `try/catch`를 적용합니다.

## 3. 스토어 설치 · 업데이트 실패 롤백 및 무결성 (N-3)

- **원자적 A/B 슬롯 기록 및 롤백(`BodockAbSlotStore`)**: 슬롯 메타데이터는 `.tmp` 임시 파일에 먼저 기록한 뒤 `rename`으로 원자 교체합니다. 설치/업데이트 중 디스크 부족·파일 시스템 예외(`FileSystemException`) 발생 시 직전 정상 슬롯의 `enabled: true` 상태를 복원합니다.
- **모듈 단위 동시성 락(`_runSerializedModuleOp`)**: 동일 모듈에 대한 중복 `installModule`/`uninstallModule` 동시 실행을 직렬화해 슬롯 경합을 차단합니다.
- **제거 시 완전 정리**: `uninstallModule`은 A/B 슬롯 디렉터리(`removeModule`)와 정규화 별칭(canonical alias)을 함께 정리하고 `installedModulesVersion`을 전파합니다.
- **일괄 업데이트 부분 실패 UX(`BodockStoreView`)**: `_updateAll(targets: ...)`는 성공한 모듈을 커밋하고, 실패한 모듈의 사유를 요약 표시하며 `'실패 항목 재시도'` 액션으로 실패 대상만 재실행할 수 있습니다.

## 4. 손상 상태 복구 · 비동기 안전성 · 전역 오류 핸들러 (N-4)

- **전역 오류 핸들러 및 민감정보 마스킹(`BodockErrorSanitizer`, `installBodockGlobalErrorHandlers`)**:
  - `apps/bodock_class`, `apps/bodock_teacher_web`, `apps/boteach` 진입점에 전역 핸들러(`FlutterError.onError`, `PlatformDispatcher.instance.onError`)를 등록합니다.
  - 쿼리 파라미터(`auth=`, `key=`, `token=`, `password=` 등), `Bearer` 토큰, JSON 민감 필드, 이메일 주소를 로그 및 사용자 노출 문자열에서 마스킹합니다.
- **손상 JSON / SharedPreferences 방어**: `BodockModuleManifest.decodeList`, `BodockPenStroke.fromJson`, `BodockOobeBridge.finalizeProfile`, `LauncherItem.fromJson`, `EngineWorkspaceState.fromJson`, `LauncherEngineClient.restoreSavedLayout`, `WorkspacePersistenceService`, `BodockCustomizationService`, `CloudNotesPanel`에서 잘못된 타입이나 손상 JSON이 앱 크래시 또는 무한 로딩으로 이어지지 않도록 격리·폴백합니다.
- **비동기 `mounted` 안전성**: 다이얼로그 상태 갱신(`ctx.mounted`), 부트스트랩 `onReady`, `BroadcastPanel` 전송 및 입력 초기화, `StudentHome` 중복 폴링 가드에 생명주기 검사를 적용합니다.
