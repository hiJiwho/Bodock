# Bo-dock 교실용 ↔ 교사용 양방향 동기화 및 인증 아키텍처

> 대상 범위: `apps/bodock_class` (교실용) ↔ `apps/bodock_teacher_web` / `apps/boteach` / `hosting/bodock-login` (교사용) ↔ `packages/bodock_kernel` (커널 · RTDB · 스토어)

## 1. 기본 RTDB 인스턴스 및 공통 규칙

- **기본 RTDB 호스트**: `https://jiwhosboardest-default-rtdb.firebaseio.com` (`kBodockDefaultRtdbBaseUrl`)
- **인증 토큰 전달**: 모든 보호 경로는 `buildBodockRtdbUri(baseUrl, path, idToken: token)`으로 `?auth=<idToken>`을 부착한다.
- **학교 코드 정규화**: RTDB 경로 세그먼트의 `schoolCode` / `schoolId`는 항상 `trim().toLowerCase()`로 정규화한다.

## 2. 데이터 경로 및 양방향 매핑

| 기능 | RTDB 경로 | 쓰기 주체 | 읽기 주체 | 인증 요구 (`database.rules.json`) | 동기화 방식 |
| --- | --- | --- | --- | --- | --- |
| **급식 호출 (개별 반)** | `eat_calls/{school}_{grade}_{classNum}.json` | 교사용 (`PATCH`: `called`, `cancelled`, `mealMessage`, `calledAt`/`cancelledAt`), 교실용 (`PATCH`: `isOnline`, `lastActive`, `acknowledged`, `response`) | 교실용 (SSE + 6초 폴링), 교사용 (온라인 학급 조회) | `.read: true`, `.write: auth != null` | `PATCH`로 교실 프레즌스(`isOnline`, `lastActive`) 보존. 취소 시 `cancelled: true`, `cancelledAt`로 교실 배너 즉시 회수 |
| **급식 호출 (전체/급식실)** | `meal_calls/{school}/latest.json` | 교사용 (`ALL` / `HALL_n` 호출 시 미러 `PATCH`) | 교실용 (6초 폴링) | `.read: true`, `.write: auth != null` | 2시간 stale 윈도우 적용, `called: false`/`cancelled: true` 시 회수 |
| **학급 쪽지 (정규)** | `messages/{school}/{grade}-{classNo\|ALL}/latest.json` | 교사용 (`PUT` 전송, `PATCH` 핀/수정, `DELETE` 삭제) | 교실용 (6초 폴링) | `.read: true`, `.write: auth != null` | 동일 `messageId`의 내용/긴급도 변경 시 알림을 드롭하지 않고 인플레이스 갱신, `null` 반환 시 삭제 회수 |
| **쪽지 확인 응답 (Ack)** | `message_responses/{respKey}.json` | 교실용 (`respondToClassroomAlert`, `?auth=` 부착) | 교사용 | `.read: true`, `.write: true` | `legacy_msg_` 확인 시 `eat_calls.acknowledged`를 덮어쓰지 않고 `message_responses`에만 기록 |
| **교사 발송 로그/미러** | `teacher_inbox/{school}/{targetKey}.json`, `eat_calls/{school}_{targetKey}/lastNote.json` | 교사용 (`POST` / `PUT`, `?auth=` 부착) | 감사/하위 호환 | `teacher_inbox`: `.write: true`, `eat_calls`: `auth != null` | 정규 `messages/.../latest.json`과 병행 기록 |
| **수행평가 · 학급 과제** | `class_tasks/{school}/{grade}-{classNo}.json` | 교사용 (`AssessmentNoticeScreen`, `TaskDock`) & 교실용 (`StudentHome`, `TaskDock`) 양방향 | 교실용 & 교사용 (SSE + 6초 폴링) | `.read: true`, `.write: true` | `BodockClassTaskSync` 기반 LWW + tombstone 병합, 웹 크로스탭 storage ping 병행 |
| **시간표 조정** | `timetable_adjustments/{school}/{grade}_{classNo}/{slotKey}.json` | 교사용 (`BodockTimetableAdjustmentService`) | 교실용 · 교사용 (`fetchRemote`) | `.read: true`, `.write: true` (`?auth=` 선택 부착) | 원격 노드 `null`/빈 맵 시 로컬 캐시도 비워 삭제 반영 |
| **특별실 예약** | `special_rooms/{school}/{roomId}/reservations/{id}.json` | 교사용 (`BodockSpecialRoomService`) | 교실용 · 교사용 (`fetchReservationsRemote`) | `.read: true`, `.write: true` (`?auth=` 선택 부착) | 원격 목록 조회 후 로컬 캐시 동기화 |
| **FCM 토큰 등록** | `fcm_tokens/{school}/{grade}-{classNo}.json` | 교실용 (Web/Android/iOS/macOS; Windows는 SSE 사용) | 푸시 발송기 | `.read: auth != null`, `.write: auth != null` | 숨김 교실 계정 `idToken` 사용 |
| **교사 프로필 (포털)** | `bodock_teachers/{uid}.json` | `hosting/bodock-login/index.html` (`PUT` + `?auth=`) | `hosting/bodock-login/index.html` (`GET` + `?auth=`) | `auth != null && auth.uid == $uid` | `result.user.getIdToken()` 부착, `isHomeroom`/`grade`/`classNo` 리다이렉트 전달 |

## 3. 인증 · 토큰 갱신 · 세션 수명주기

1. **숨김 교실 계정 (`BodockClassroomIdentityService`)**
   - 이메일 형식: `{grade}{classNum:02d}@{schoolId}.bodock.local`
   - `BodockClassroomAuthSession`은 `idToken`, `refreshToken`, `expiresAtMs`를 유지하며 `isExpiringSoon(bufferMs: 5분)`으로 만료 임박 여부를 판단한다.
   - `ensureClassroomAuthIdToken({forceRefresh})`는 단일 비행(`_classroomAuthInFlight`)으로 동시 호출을 합치고, `refreshToken`이 있으면 `securetoken.googleapis.com/v1/token`으로 선갱신한 뒤 실패 시 `signInOrSignUp`으로 폴백한다.
   - Windows 포함 모든 교실 플랫폼에서 `BodockClassShell` 준비 완료 시 및 앱 `resumed` 복귀 시 자동으로 토큰 확보/갱신을 수행한다.
2. **401/403 자동 갱신 및 1회 재시도**
   - 커널 `sys-rtdb`(`get`/`set`/`patch`/`remove`), `_pollClassroomAlerts`, `respondToClassroomAlert`와 교사용 웹 `TeacherSession.rtdbRequestWithRetry` 모두 HTTP `401`/`403` 수신 시 토큰을 1회 강제 갱신 후 재시도한다.
   - 재시도도 `401`/`403`일 때만 `_sysRtdbAuthBlocked` 또는 `_rtdbUnauthorizedPaths`에 등록한다.
3. **학급/학교 전환 및 로그아웃**
   - `saveOobeProfile` / `sys-school.setProfile`에서 기존 학급이 다른 학교·학년·반·역할로 전환되거나 `resetOobe`가 호출되면 `_onClassroomIdentityChanged()`가 이전 인증 세션·차단 경로·알림 상태를 정리하고 활성 SSE/폴링을 새 학급 기준으로 재구독한다.
   - `sys-auth.getSession`은 `expiresAt` 만료 여부를 검사해 `expired: true`를 반환하고, `sys-auth.logout`은 교사/클라우드/교실 토큰과 차단 플래그를 모두 정리한다.

## 4. 오프라인 대기 큐 및 스토어 업데이트 반영

- **오프라인 RTDB 쓰기 큐**: `sys-rtdb`의 `set`/`patch`/`remove`가 네트워크 예외로 실패하면 경로 기준 LWW로 `_pendingRtdbWrites`에 적재하고, 네트워크 복구(`_onConnectivityRecovered`) 또는 인증 토큰 복구 시 `flushPendingRtdbWrites()`로 자동 재전송한다.
- **스토어 설치/업데이트 반영**:
  - 명시적 스토어 설치/업데이트(`installModule` / `updateModule`)는 A/B 슬롯을 즉시 교체(`skipIfInUse: false`)하며, 백그라운드 `silentSyncAndForceUpdateAll`은 `skipIfInUse: true`를 사용하고 실제 슬롯 교체가 일어난 경우에만 `_installed`와 `_availableUpdates`를 커밋해 스플릿 브레인을 방지한다.
  - 설치/업데이트 커밋 시 `_commitInstalledModule()`이 동일 정규 ID의 레거시 별칭 키를 정리하고 `installedModulesVersion`을 증가시키며, 스토어 제거 시에도 `onModuleInstalled` 콜백과 `notifyListeners()`로 런처/서랍 UI를 즉시 갱신한다.
