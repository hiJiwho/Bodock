# Bo-dock 학생 무가입 참여 · 교실 도우미 도구 · 데이터 백업 안내

이 문서는 Bo-dock(보독)의 **학생 무가입 6자리 코드/QR 참여 흐름**, **교실 도우미 위젯(타이머·뽑기·소음계·모둠 점수판) 상호작용 및 동기화**, **교사용 모듈 라이브러리 큐레이션**, **로컬 데이터 백업 내보내기(JSON/CSV)** 및 **오프라인·저사양 환경 운용 지침**을 정리합니다.

> **보독·코독 분리 원칙**: Bo-dock 스토어(`hosting/bodock/store/registry.json`, `hosting/bodock/registry.json`)는 기존 36개 보독 모듈만 유지하며 Codock 모듈을 포함하지 않습니다. TBP 뷰어는 데스크톱 앱 전용을 유지합니다.

---

## 1. 학생 무가입 코드 / QR 참여 흐름 (O-1)

### 1.1 개인정보 최소화 원칙
- 학생은 개인 Google 계정 로그인, 실명, 이메일, 전화번호를 입력하지 않습니다.
- 입장 시 수집하는 값은 **6자리 참여 코드**와 **닉네임 또는 출석 번호(최대 24자)**뿐입니다.
- RTDB 보안 규칙(`database.rules.json`)의 `$other: { ".validate": false }`를 통해 허용되지 않은 필드(실명·이메일·전화번호 등)의 기록을 원천 차단합니다.

### 1.2 사용 흐름
1. **교사 세션 시작**: `apps/bodock_teacher_web` 대시보드의 **학생 무가입 코드 · QR 실시간 참여 세션** 카드에서 `참여 세션 열기`를 누르고 질문 유형(O/X 투표, 객관식 퀴즈, 단답형 응답, 손들기·확인)과 문항을 입력한 뒤 세션을 시작합니다.
2. **코드 / QR 안내**: 발급된 **6자리 숫자 코드**와 `BodockLocalQrView`로 생성된 QR 코드(`https://bodock.web.app/join/?code=123456`)를 교실 화면에 띄웁니다.
3. **학생 입장 (`hosting/bodock/join/index.html`)**: 학생은 스마트폰/태블릿/크롬북 브라우저에서 QR을 스캔하거나 `https://bodock.web.app/join/`에 접속해 6자리 코드와 닉네임(또는 번호)을 입력합니다.
4. **실시간 상호작용 & 집계**: 학생이 응답 또는 손들기 상태를 보내면 교사 콘솔에 참가자 수, 응답 수, 손들기 수, 선택지별 막대 그래프/단답형 목록이 실시간으로 집계됩니다.
5. **세션 제어**: 교사는 질문 변경(이전 응답 초기화 포함), 6자리 코드 재발급, 응답 초기화(확인 다이얼로그 포함), 세션 종료를 실행할 수 있습니다. 종료 시 `class_session_codes/{code}` 인덱스가 즉시 삭제됩니다.

### 1.3 RTDB 데이터 경로 및 보안 규칙
기존 `eat_calls`, `messages`, `class_tasks` 경로는 전혀 변경하지 않고 아래 신규 경로만 사용합니다.

| RTDB 경로 | 읽기 권한 | 쓰기 권한 | 용도 |
|---|---|---|---|
| `class_session_codes/{joinCode}` | 공개 (`true`) | 인증 교사 (`auth != null`) | 6자리 코드 → `{schoolCode, classKey, sessionId, status, updatedAt}` 역조회 |
| `class_sessions/{schoolCode}/{classKey}/meta` | 공개 (`true`) | 인증 교사 (`auth != null`) | 세션 제목·상태(`active`/`ended`)·현재 코드 |
| `class_sessions/{schoolCode}/{classKey}/active_question` | 공개 (`true`) | 인증 교사 (`auth != null`) | 현재 질문·유형·선택지 |
| `class_sessions/{schoolCode}/{classKey}/participants/{pid}` | 인증 교사 (`auth != null`) | 교사 또는 활성 세션 학생 | 학생 닉네임·입장 시각·손들기 여부 (`$other: false`) |
| `class_sessions/{schoolCode}/{classKey}/responses/{pid}` | 인증 교사 (`auth != null`) | 교사 또는 활성 세션 학생 | 학생 응답(`answer <= 200자`, `$other: false`) |

---

## 2. 교실 도우미 위젯 상호작용 개선 (O-2)

- **상태 저장 및 복원**:
  - `BodockClockTimerPanel`: `bodock_clock_timer_state_v1`에 타이머/스톱워치 상태 저장·복원.
  - `BodockRandomDicePanel` ↔ 홈 위젯(`bodock_random_picker`): 공통 `bodock_randomdock_state_v1` 키를 병합 읽기/쓰기하여 홈 위젯에서 뽑기·주사위·초기화한 결과가 모듈 화면과 즉시 동기화되고 앱 재시작 후에도 `currentPicks`, `diceValues`, `mode`, `roster`, `groups`가 복원됩니다.
  - `BodockNoiseMeterPanel`: `bodock_noise_meter_state_v1`에 기준 데시벨·최고 데시벨(`peakDb`)·초과 횟수(`overLimitCount`)·로그를 함께 저장·복원합니다.
  - `BodockTeamScoreboardPanel`: `bodock_scoreboard_state_v1`에 모둠 수와 모둠별 점수를 저장·복원합니다.
- **실수 초기화 방지**: 타이머, 스톱워치, 랜덤 뽑기(홈 위젯 및 모듈), 학생 명단 비우기, 소음 기록, 모둠 점수판 초기화 시 모두 확인 `AlertDialog`를 거칩니다.
- **전자칠판 키보드·접근성**: `FocusTraversalGroup` + `CallbackShortcuts` (`Space` 시작/뽑기/측정, `R` 확인 초기화, `1~6`/숫자 키패드 프리셋·모드·모둠 +1점), 44~48dp 이상 터치 타깃, `bodockDisableAnimationsOf(context)` 모션 최소화 및 고대비 테두리를 존중합니다.
- **NoiseDock 무음·권한 없음 폴백**: 마이크 권한이 거부되었거나 마이크가 없는 환경에서는 안내 배너 아래에 `조용 40dB` · `주의 테스트` · `초과 테스트` 시뮬레이션 버튼을 제공해 교실 안내 시연이 가능합니다.

---

## 3. 교사용 모듈 라이브러리 큐레이션 보강 (O-3)

- `hosting/bodock/store/registry.json` 및 `hosting/bodock/registry.json`의 전체 36개 모듈에 `category`, `subjects`(교과), `gradeBands`(학년), `lessonPhases`(차시·용도) 메타데이터를 추가하고 두 파일을 바이트 단위로 동일하게 유지합니다.
- `BodockModuleManager`에 즐겨찾기(`bodock_favorite_modules_v1`)와 최근 사용(`bodock_recent_modules_v1`) 로컬 저장을 추가하고, `BodockStoreView`에서 교과·학년·차시·즐겨찾기·최근 사용 필터 칩과 카드 즐겨찾기 별표 토글을 제공합니다.

---

## 4. 로컬 데이터 백업 내보내기 및 오프라인·저사양 모드 안내 (O-4)

### 4.1 백업 내보내기 (`BodockBackupExportService`)
- **경로**:
  - 교사용 웹 콘솔(`apps/bodock_teacher_web`): 대시보드 **빠른 작업 → 데이터 백업 내보내기** 카드 (`BackupExportDialog`)
  - 교실 앱(`apps/bodock_class`): 설정 → **시스템 · 업데이트 → 데이터 백업 · 내보내기 (JSON / CSV)** (`bodock_settings_backup_export_tile`)
- **포함 범위**: 학급/OOBE 설정, 워크스페이스 레이아웃·루틴 프리셋, 수행평가·공지·쪽지·클라우드 메모, 시간표 보강·특별실 예약, 즐겨찾기/최근 사용·도우미 위젯 상태.
- **자동 제외(보안)**: `sys-auth`, OAuth 세션, Drive 토큰 등 인증 정보와 임시 캐시는 allowlist 및 차단 키워드 필터로 자동 제외됩니다.
- **내보내기 형식**: 들여쓰기된 결정적 JSON(`.json`) 및 엑셀 호환 UTF-8 BOM RFC-4180 CSV(`.csv`), 웹 브라우저 파일 다운로드 / 데스크톱 로컬 파일 저장 / 클립보드 복사 지원.

### 4.2 오프라인 · 저사양 교실 PC 운용 안내
- **오프라인 캐시**: 시간표·급식·수행평가·루틴 프리셋·도우미 위젯 상태는 모두 로컬 `SharedPreferences`에 저장되므로 일시적 네트워크 단절 시에도 교실 도우미(타이머·뽑기·점수판·소음계 테스트)와 로컬 백업 내보내기를 계속 사용할 수 있습니다.
- **저사양·모션 최소화**: OS 또는 브라우저의 `동작 줄이기(prefers-reduced-motion)` 설정을 켜면 홈 위젯 스핀 애니메이션, 타이머 종료 펄스, 전환 애니메이션이 즉시 축소/생략되어 구형 교실 PC와 전자칠판에서도 반응성이 유지됩니다.
- **배포 주의**: `bodock.753210.xyz` 도메인 배포 시 기존 원칙대로 `firebase.bl2.json`을 사용합니다.
