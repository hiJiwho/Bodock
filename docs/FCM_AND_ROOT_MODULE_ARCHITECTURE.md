# Bo-dock 급식 호출 FCM·숨김 교실 계정 & 동결 커널·루트 모듈 아키텍처 (Track ③)

## 1. 급식 호출 알람 (Boardest 방식 숨김 교실 계정 + FCM / Windows SSE)

### 1.1 숨김 교실 계정 (`BodockClassroomIdentity`)
- 교실 PC/태블릿은 학생 개인 Google 계정 로그인 없이 `(schoolId, grade, classNum)` 기반의 결정적 숨김 계정을 사용합니다.
- 계정 형식: `{grade}{classNum:02d}@{schoolId}.bodock.local` (예: `302@7010537.bodock.local`)
- 인증: Firebase Auth REST(`signInWithPassword` → 미존재 시 `signUp`)로 발급한 ID Token을 `BodockModuleManager.setClassroomAuthIdToken()`으로 주입하면 RTDB SSE 요청(`?auth=<idToken>`)에 자동 첨부됩니다.

### 1.2 플랫폼별 실시간 급식 호출 수신
| 플랫폼 | 수신 채널 | 경로 / 방식 | 백그라운드 동작 |
|---|---|---|---|
| **Web / Android / iOS / macOS** | Firebase Cloud Messaging (FCM) | `fcm_tokens/{schoolId}/{grade}-{classNo}` 토큰 등록 | 브라우저/OS 푸시 알림 + 앱 포그라운드 배너 |
| **Windows (데스크톱)** | Firebase RTDB SSE (`Accept: text/event-stream`) | `eat_calls/{schoolId}_{grade}_{classNo}.json` | 6초 폴링 병행 + SSE 세대 가드(`_classroomSseGeneration`) + 향후 트레이 상주(`Shell_NotifyIconW`) |

### 1.3 교사 측 호출 페이로드 (`database.rules.json` 정합)
- `apps/bodock_teacher_web/lib/screens/meal_call_screen.dart` 및 `hosting/bodock/web-modules/meal/index.html`은 모두 `schoolCode`, `grade`, `classNum`, `cafeteria`, `called`, `active`, `message`, `sender`, `updatedAt` 필드를 함께 기록합니다.

---

## 2. 보독 동결 커널(Frozen Kernel) + 루트 모듈(Root Module) 아키텍처

### 2.1 목표
- 호스트 바이너리(Windows/Android/Web 셸)는 **동결된 최소 커널(Layer 0)**과 **루트 모듈(`root`)**만 내장합니다.
- 호스트 재설치 없이 루트 모듈이 원격 레지스트리(`hosting/bodock/store/registry.json`)에서 OOBE, 1차/2차/3차 모듈, 홈 위젯을 동적으로 다운로드·설치·핫스왑합니다.

### 2.2 부트스트랩 시퀀스 (`BodockRootBootstrapPlan`)
1. **Layer 0 (Frozen Host)**: `BodockAbSlotStore` + `BodockEvcRuntime` + `BodockRootBridge`만 초기화.
2. **Root Module (`root`) 로드**: `BodockClassShell`의 `BodockBootstrapScreen.onReady`에서 `BodockModuleManager.runDefaultRootBootstrapOnce()`를 호출하여 세션당 1회 기본/원격 `BodockRootBootstrapPlan`을 실행합니다(레지스트리 미로드 시 자동 `fetchRegistry()` 선행).
3. **동적 설치**: `BodockRootBootstrapPlan`의 `bootstrapModules`, `defaultWidgets`를 순서대로 다운로드 → SHA-256 검증 → A/B 슬롯 스테이징(네이티브 `oobe`는 건너뜀).
4. **홈 위젯 반영**: Codock에서 `hasWidget: true`로 패키징된 `.flutter.BDM` (`buildWidget([Map<String, dynamic> params])`) 또는 `.web.BDM` (`widget.html`)을 런처 홈 그리드에 즉시 등록.

---

## 3. 수동/인프라 후속 작업 (Firebase Spark / 배포)
- Firebase Cloud Messaging 활성화 및 웹 VAPID 키 발급 시 `fcm_tokens/` 쓰기 규칙을 `database.rules.json`에 적용(현재 규칙 초안 반영 완료).
- Windows 트레이 상주·로컬 알림(`Shell_NotifyIconW` 또는 `system_tray`/`local_notifier`)은 실제 러너 경로인 `apps/bodock_class/windows/`에서 MSVC(`/W4 /WX`, `shell32.lib` 링크) 빌드 검증 환경과 함께 적용 예정.
