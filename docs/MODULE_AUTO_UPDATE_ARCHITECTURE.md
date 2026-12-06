# Bo-dock 모듈 자동 업데이트 아키텍처

> **문서 버전**: 2.0.0  
> **최종 수정일**: 2026-12-06  
> **관련 코드**: `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/ui/bodock_bootstrap_screen.dart`, `packages/bodock_kernel/lib/src/boardest_ui/bodock_module_launcher.dart`

---

## 목차

1. [아키텍처 개요 및 설계 목표](#1-아키텍처-개요-및-설계-목표)
2. [이중 레지스트리 토폴로지 및 SemVer 비교](#2-이중-레지스트리-토폴로지-및-semver-비교)
3. [버전 독립적 모듈 조회 (`findModuleById`)](#3-버전-독립적-모듈-조회-findmodulebyid)
4. [부팅 시 사일런트 강제 자동 업데이트 (`silentSyncAndForceUpdateAll`)](#4-부팅-시-사일런트-강제-자동-업데이트-silentsyncandforceupdateall)
5. [바운디드 오프라인 폴백 타임아웃 (5초)](#5-바운디드-오프라인-폴백-타임아웃-5초)
6. [무결성 검증 및 Zip-Slip 경로 포함 검증](#6-무결성-검증-및-zip-slip-경로-포함-검증)
7. [원자적 모듈 스테이징 및 교체 (Atomic Staging & Replacement)](#7-원자적-모듈-스테이징-및-교체-atomic-staging--replacement)
8. [장애 시나리오별 복구 매트릭스](#8-장애-시나리오별-복구-매트릭스)
9. [운영 및 테스트 검증 기준](#9-운영-및-테스트-검증-기준)

---

## 1. 아키텍처 개요 및 설계 목표

Bo-dock은 교실 전자칠판(**Bo-dock Class**)과 교사 PC(**Bo-dock Tools**)에서 OS 바이너리 재설치 없이 시스템 서비스(Layer 1A), 퍼스트파티 네이티브 모듈(Layer 1B), 서드파티 웹 모듈(Layer 2)을 최신화하는 **Layer 0 핫스왑(Hot-Swap) 모듈 자동 업데이트 아키텍처**를 사용합니다.

### 핵심 설계 원칙

| 원칙 | 구현 메커니즘 | 달성 효과 |
| --- | --- | --- |
| **버전 독립적 조회** | `findModuleById(id)` + 버전 없는 단일 디렉터리 (`bodock_modules/<id>`) | 모듈 업데이트 후에도 위젯 참조·딥링크(`--module=<id>`)·IPC가 깨지지 않음 |
| **부팅 시 무인 강제 최신화** | `BodockBootstrapScreen` → `silentSyncAndForceUpdateAll` | 교실 기기에서 사용자가 수동 업데이트하지 않아도 매 실행 시 최신 모듈 유지 |
| **바운디드 오프라인 폴백** | **5초 하드 타임아웃** + 공유 `deadline` + 로컬 캐시 즉시 진입 | 학교 방화벽·블랙홀 네트워크·완전 오프라인에서도 최대 5초 내 수업 화면 진입 |
| **공급망·파일시스템 보안** | SHA-256 검증 + 원시 경로 차단 + `_isPathWithin` Zip-Slip 검증 | 변조 번들 및 상위 디렉터리 덮어쓰기 공격 원천 차단 |
| **원자적 교체 (Atomicity)** | `.staging_<id>_<ts>` 해제 → `.backup_<id>_<ts>` 백업 → `rename` 스왑 | 업데이트 도중 오류·강제 종료가 발생해도 손상된 반파 모듈이 남지 않음 |

### 전체 아키텍처 흐름

```mermaid
flowchart TB
    BOOT["앱 부팅 (BodockBootstrapScreen)"] --> LOAD["loadLocalState() - SharedPreferences 복원"]
    LOAD --> CHECK{"OOBE 완료 && 필수 sysmod 존재?"}
    CHECK -- "Yes (Fast-Boot)" --> SYNC["silentSyncAndForceUpdateAll(timeout: 5s)"]
    CHECK -- "No (최초 부팅)" --> OOBE["필수 sysmod 설치 + OOBE 마법사"]

    subgraph REG["이중 레지스트리 병렬 조회"]
        SYS["bdo.web.app/sysmod/registry.json (Layer 1A)"]
        STORE["hijiwho.github.io/Bodock-store/registry.json (Layer 1B/2)"]
    end

    SYNC --> REG
    REG -- "응답 성공" --> TARGET["3단계 업데이트 대상 수집 (sysmod / firstmod+3rd / 누락 코어 Dock)"]
    REG -- "5초 타임아웃 / 오프라인" --> FALLBACK["기존 _installed 로컬 모듈로 즉시 부팅"]

    TARGET --> POOL["4-Worker 병렬 큐 (공유 deadline 잔여 시간 제한)"]
    POOL --> INSTALL["installModule: SHA-256 -> Zip-Slip -> .staging -> .backup -> rename"]
    INSTALL --> READY["메인 런처 / 교사 대시보드 진입"]
    FALLBACK --> READY
    OOBE --> READY
```

---

## 2. 이중 레지스트리 토폴로지 및 SemVer 비교

`BodockModuleManager`는 신뢰 경계가 다른 두 원격 레지스트리를 병렬로 조회합니다.

1. **Layer 1A 시스템 모듈 레지스트리 (`sysmodRegistryUrl`)**
   - URL: `https://bdo.web.app/sysmod/registry.json`
   - 대상: `requiredSystemModuleIds` 11종 (`sys-store`, `sys-auth`, `sys-rtdb`, `sys-drive`, `sys-neis`, `sys-school`, `sys-pdf`, `sys-tbp`, `sys-ppt-overlay`, `sys-hwp`, `second-layer`)
   - 정책: 필수 탑재 및 제거 불가(`uninstallModule`에서 `isService` 차단). 업데이트 전용.

2. **퍼블릭 스토어 레지스트리 (`registryUrl`)**
   - URL: `https://hijiwho.github.io/Bodock-store/registry.json`
   - 대상: Layer 1B 퍼스트파티(`firstmod`) 및 Layer 2 서드파티(`secondmod`) 모듈.

### SemVer 버전 비교 (`isNewerVersion(remote, local)`)
1. 앞쪽 `v`/`V` 접두사를 제거하고 `core`(Major.Minor.Patch), `preRelease`(`-` 이후), `buildNumber`(`+` 이후 정수)로 파싱합니다.
2. `core` 세그먼트를 좌측부터 정수 비교합니다 (`2.0.0 > 1.9.9`).
3. `core`가 같으면 정식 릴리즈가 프리릴리즈보다 우선합니다 (`1.0.0 > 1.0.0-beta`).
4. `core`와 `preRelease`가 모두 같으면 `buildNumber`를 정수 비교합니다 (`1.0.0+2 > 1.0.0+1`).

---

## 3. 버전 독립적 모듈 조회 (`findModuleById`)

모듈 식별자나 디스크 경로에 버전 번호를 결합하면(예: `mod-clock-1.3.0`), 자동 업데이트 직후 기존 위젯·바로가기·IPC 호출이 구버전 경로를 참조하여 실행에 실패할 수 있습니다. `BodockModuleManager.findModuleById(String id)`는 **버전과 완전히 무관하게 `id`만으로 모듈을 해석**합니다.

### 3단계 조회 우선순위 (`bodock_module_manager.dart`)

| 우선순위 | 조회 소스 | 동작 설명 |
| --- | --- | --- |
| **1순위** | `_installed[id]` | 로컬에 설치·활성화된 최신 매니페스트를 즉시 반환 (버전 필터링 없음). `localPath`는 항상 `<ApplicationSupportDirectory>/bodock_modules/<id>`로 고정됨. |
| **2순위** | `allCatalogModules` | 설치 맵에 없으면 원격 레지스트리(`_sysmodRegistry` + `_registry`)와 내장 카탈로그가 병합된 목록에서 `m.id == id`를 검색. |
| **3순위** | `_knownBuiltInNativeModuleIds` / `builtInCatalogModules` | 오프라인 또는 레지스트리 미동기화 상태에서도 코어 네이티브 Dock 모듈(`mod-noisedock`, `second-layer` 등)에 대한 안전한 폴백 매니페스트를 합성해 반환하므로 버전 불일치로 인한 실행 실패가 발생하지 않음. |

### `BodockModuleLauncher` 연동
- 런처가 `openById(moduleId)`를 호출할 때 `findModuleById`로 조회한 모듈이 `isUrlOnly == true`인 `secondmod`라면, 자동으로 `second-layer` 호스트를 조회해 `url`, `title`, `moduleId` 파라미터를 위임합니다.

---

## 4. 부팅 시 사일런트 강제 자동 업데이트 (`silentSyncAndForceUpdateAll`)

`BodockModuleManager.silentSyncAndForceUpdateAll({Duration timeout = const Duration(seconds: 6)})`는 매 부팅 시 사용자 확인 프롬프트 없이 백그라운드에서 모든 모듈을 최신 상태로 강제 동기화합니다.

### 시퀀스 다이어그램

```mermaid
sequenceDiagram
    participant Boot as BodockBootstrapScreen
    participant Mgr as BodockModuleManager
    participant Sys as sysmod registry (bdo.web.app)
    participant Store as store registry (Bodock-store)
    participant FS as Local Filesystem

    Boot->>Mgr: loadLocalState()
    Mgr-->>Boot: _installed 및 OOBE 상태 복원
    Boot->>Mgr: silentSyncAndForceUpdateAll(timeout: 5s)
    Note over Boot,Mgr: 외부 .timeout(5s, onTimeout: () => 0) 이중 가드 적용

    par 이중 레지스트리 병렬 조회 (각 timeout 제한)
        Mgr->>Sys: fetchSysmodRegistry(force: true)
        Mgr->>Store: fetchRegistry(force: true)
    end

    Mgr->>Mgr: 3단계 타겟 수집 (sysmod / firstmod+3rd / 누락 코어 Dock)
    loop 4-Worker 병렬 풀 (deadline 이전까지)
        Mgr->>FS: installModule(mod).timeout(remaining)
        Note over Mgr,FS: 개별 실패는 catch로 격리하여 나머지 계속 진행
    end
    Mgr-->>Boot: updatedCount 반환 (예외 미전파)
    Boot->>Boot: widget.onReady() -> 메인 화면 즉시 진입
```

### 3단계 업데이트 대상 수집 규칙

1. **1단계 — 필수 및 전체 Layer 1A `sysmod` 강제 동기화**
   - `requiredSystemModuleIds` 11종과 원격 `sysmod` 전체를 검사합니다.
   - 미설치(`local == null`)이거나, `isNewerVersion(remote, local)`이거나, **`remote.version != local.version`**(버전 불일치·롤백 포함)이면 무조건 업데이트 대상(`targets`)에 추가합니다.
2. **2단계 — 설치된 `firstmod` 및 서드파티 모듈 검사**
   - `firstmod` 모듈: `isNewerVersion(remote, local) || remote.version != local.version` 시 강제 업데이트합니다.
   - 서드파티(`isThirdParty`) 모듈: `isNewerVersion(remote, local)`일 때만 상위 버전으로 업데이트합니다.
3. **3단계 — 현재 역할(`_userRole`)의 누락 코어 Dock 모듈 자동 보충**
   - 기본 코어 9종(`mod-clock`, `mod-timetable`, `mod-meal`, `mod-cloud`, `mod-assessment`, `mod-pendock`, `mod-randomdock`, `mod-filesdock`, `mod-noisedock`)과, `_userRole == 'teacher'`인 경우 교사용 4종(`mod-teacher`, `mod-mealcall-teacher`, `mod-msgdock-teacher`, `mod-assessment-teacher`) 중 미설치된 모듈을 `combinedRemote[coreId] ?? findModuleById(coreId)`로 자동 보충합니다.

### 제한된 병렬 워커 풀 (`maxConcurrency = 4`)
- 수집된 `targets`는 최대 **4개의 비동기 워커(`maxConcurrency = 4`)**가 공유 커서(`cursor`)로 병렬 처리합니다.
- 각 워커는 매 작업 시작 전 `DateTime.now().isAfter(deadline)`을 검사하고, `remaining = deadline.difference(DateTime.now())`를 계산해 `installModule(mod).timeout(remaining)`으로 호출합니다.
- 개별 모듈의 다운로드·검증 실패는 `catch (_)`로 격리되어 나머지 모듈 동기화를 방해하지 않습니다.

---

## 5. 바운디드 오프라인 폴백 타임아웃 (5초)

학교 방화벽의 패킷 드롭(Blackhole)이나 오프라인 환경에서 부팅이 멈추는 것을 막기 위해 **이중 5초 바운디드 타임아웃**을 적용합니다.

### 부팅 호출부 (`BodockBootstrapScreen._initSystemAndCatalog`)
```dart
try {
  await widget.manager
      .silentSyncAndForceUpdateAll(timeout: const Duration(seconds: 5))
      .timeout(const Duration(seconds: 5), onTimeout: () => 0);
} catch (_) {
  // Offline or slow network: proceed directly to boot without blocking.
}
if (mounted) {
  widget.onReady();
}
```

### 계층별 타임아웃 및 오프라인 복원력
| 계층 | 제한 시간 | 타임아웃/오류 시 동작 |
| --- | --- | --- |
| **부팅 외곽 가드 (`BodockBootstrapScreen`)** | **5초 (`Duration(seconds: 5)`)** | `onTimeout: () => 0` 반환 후 즉시 `widget.onReady()` 호출 |
| **동기화 내부 데드라인 (`silentSyncAndForceUpdateAll`)** | 전달된 `timeout` (부팅 시 **5초**, 단독 호출 기본 **6초**) | 레지스트리 조회 및 모든 워커의 잔여 시간(`remaining`)을 단일 `deadline`으로 엄격 제한 |
| **네트워크 프록시 & 재시도 (`BodockHttpOverrides`)** | 연결 15초 / `SocketException` 시 300ms 후 1회 재시도 | Windows WinINET 시스템 프록시 자동 인식 및 표준 브라우저 `User-Agent` 적용 |
| **오프라인 상태 보장** | 즉시 (0ms) | `loadLocalState()`로 복원된 기존 `_installed` 모듈과 로컬 캐시(`_cachedTodayTimetable`, `_cachedTodayMeal`, `_cachedTomorrowMeal`)로 정상 수업 진행 |

---

## 6. 무결성 검증 및 Zip-Slip 경로 포함 검증

`.bodock` 번들은 표준 ZIP 아카이브이므로 `installModule`은 디스크에 어떤 파일도 쓰기 전 3단계 보안 검증을 강제합니다.

### 1단계: SHA-256 다이제스트 검증
- 매니페스트에 `sha256`이 지정되어 있으면 다운로드한 바이트 배열의 SHA-256 해시를 계산해 대조합니다.
- 불일치 시 ZIP 디코딩 자체를 수행하지 않고 `StateError('SHA-256 mismatch ...')`로 즉시 중단합니다.

### 2단계: ZIP 엔트리 원시 경로 사전 차단
- 모든 엔트리 이름의 `\`를 `/`로 통일한 뒤 아래 조건을 즉시 거부합니다:
  - 빈 경로 (`rawEntryName.isEmpty`)
  - 루트 절대 경로 (`rawEntryName.startsWith('/')`)
  - Windows 드라이브 경로 (`RegExp(r'^[a-zA-Z]:').hasMatch(rawEntryName)`)

### 3단계: 경로 세그먼트 정규화 및 포함 검증 (`_isPathWithin`)
`stagingDir.path`와 엔트리 경로를 조합한 `outPath`를 `_normalizePathSegments`로 `.` / `..`까지 완전히 해석한 뒤, 최종 경로가 반드시 `stagingDir` 하위에 포함되는지 검증합니다.

```dart
static bool _isPathWithin(String parentDir, String childPath) {
  final normParent = _normalizePathSegments(parentDir);
  final normChild = _normalizePathSegments(childPath);
  if (normChild.length < normParent.length) return false;
  for (var i = 0; i < normParent.length; i++) {
    if (normChild[i] != normParent[i]) return false;
  }
  return true;
}
```

### 공격 벡터별 방어 결과

| 악성 엔트리 예시 | 탐지 단계 | 결과 |
| --- | --- | --- |
| `/etc/passwd` | 2단계 (`startsWith('/')`) | 차단 (`Invalid zip entry path`) |
| `C:\Windows\System32\evil.dll` | 2단계 (`^[a-zA-Z]:`) | 차단 (`Invalid zip entry path`) |
| `../../bodock_modules/sys-auth/service.js` | 3단계 (`_isPathWithin`) | 차단 (`Zip-slip path traversal detected`) |
| `a/b/../../../../escape.txt` | 3단계 (`..` 스택 팝 후 접두사 불일치) | 차단 (`Zip-slip path traversal detected`) |
| `..\outside\payload.js` | 2단계 `\`→`/` 변환 + 3단계 검증 | 차단 (`Zip-slip path traversal detected`) |

---

## 7. 원자적 모듈 스테이징 및 교체 (Atomic Staging & Replacement)

활성 디렉터리(`bodock_modules/<id>`) 위에 직접 압축을 풀면 중단 시 파일이 손상됩니다. Bo-dock은 동일 파일시스템(`bodock_modules/`) 내부에서 **스테이징 → 백업 → 원자적 `rename` 스왑 → 실패 시 롤백** 프로토콜을 수행합니다.

### 파일시스템 디렉터리 레이아웃

| 디렉터리 | 경로 패턴 | 역할 |
| --- | --- | --- |
| **활성 디렉터리** | `<root>/<id>` | 런타임(`readModuleFile`)이 읽는 버전 독립적 정규 경로 |
| **스테이징 디렉터리** | `<root>/.staging_<id>_<microsecondsSinceEpoch>` | ZIP 검증 및 전체 압축 해제용 임시 격리 공간 |
| **백업 디렉터리** | `<root>/.backup_<id>_<microsecondsSinceEpoch>` | 스왑 직전 기존 활성 버전을 보존하는 롤백용 백업 |

### 상태 전이 다이어그램

```mermaid
stateDiagram-v2
    [*] --> StagingCreated: 1. .staging_<id>_<ts> 생성
    StagingCreated --> Unpacked: 2. 모든 엔트리 Zip-Slip 검증 및 해제 완료
    StagingCreated --> CleanupStaging: 검증 실패 / I/O 오류
    Unpacked --> BackupMoved: 3. 기존 <id> -> .backup_<id>_<ts> rename
    Unpacked --> Swapped: 신규 설치 (기존 <id> 없음)
    BackupMoved --> Swapped: 4. .staging_<id>_<ts> -> <id> rename
    BackupMoved --> Rollback: 스왑 rename 실패
    Rollback --> CleanupStaging: .backup -> <id> 즉시 복원
    Swapped --> Persisted: 5. .backup 삭제 + _installed 영속화
    CleanupStaging --> [*]: 예외 전파 (구버전 100% 보존)
    Persisted --> [*]: 신버전 활성화 완료
```

### 5단계 실행 절차
1. **격리 해제**: `.staging_<id>_<ts>` 내부에만 모든 파일과 하위 디렉터리를 기록합니다.
2. **구버전 백업**: 기존 `<id>` 디렉터리가 존재하면 삭제하지 않고 `.backup_<id>_<ts>`로 `rename`합니다.
3. **원자적 스왑**: `.staging_<id>_<ts>`를 `<id>`로 `rename`합니다. 동일 마운트 포인트 내 `rename`은 OS 파일시스템 수준에서 원자적으로 처리됩니다.
4. **자동 롤백 및 정리**: 스왑 `rename`이 실패하고 `<id>`가 비어 있으면 즉시 `.backup_<id>_<ts>`를 `<id>`로 복원합니다. 어떤 단계에서든 예외가 발생하면 외곽 `catch` 블록이 잔여 `.staging_<id>_<ts>`를 삭제합니다.
5. **백업 정리 및 영속화**: 스왑이 성공하면 `.backup_<id>_<ts>`를 재귀 삭제하고(Windows 파일 잠금 등으로 삭제가 실패해도 설치 성공 상태는 유지), `_installed[id]`를 갱신한 뒤 `SharedPreferences`에 영속화합니다.

---

## 8. 장애 시나리오별 복구 매트릭스

| 장애 시나리오 | 발생 시점 | 커널 동작 및 복구 결과 | 활성 모듈 상태 |
| --- | --- | --- | --- |
| **완전 오프라인 / 방화벽 블랙홀** | 부팅 시 `silentSyncAndForceUpdateAll` | 5초 바운디드 타임아웃 발동 → `0` 반환 후 로컬 캐시로 즉시 부팅 | 기존 설치 버전 정상 동작 |
| **이중 레지스트리 중 1곳만 장애** | 병렬 레지스트리 조회 | 정상 응답한 레지스트리 결과만으로 업데이트 대상 산출 | 정상 레지스트리 모듈 최신화 |
| **일부 모듈 다운로드 실패 / 5초 초과** | 4-Worker 병렬 다운로드 중 | 해당 워커 예외 격리 또는 `deadline` 도달 시 조기 종료 | 성공 모듈만 최신화, 나머지 구버전 보존 |
| **SHA-256 해시 불일치** | ZIP 디코딩 직전 | `StateError` 발생 및 즉시 중단 (디스크 기록 없음) | 기존 설치 버전 100% 보존 |
| **Zip-Slip 경로 탈출 감지** | `.staging` 해제 중 | `StateError` 발생 → `.staging_<id>_<ts>` 전체 삭제 | 기존 설치 버전 100% 보존 |
| **활성 디렉터리 `rename` 실패** | `.staging` → `<id>` 스왑 시 | `.backup_<id>_<ts>` → `<id>` 자동 롤백 + `.staging` 정리 | 구버전으로 자동 복구 |
| **백업 폴더 삭제 잠금 (Windows)** | 스왑 완료 후 `.backup` 삭제 시 | 삭제 오류 무시, `_installed` 영속화 및 `notifyListeners()` 정상 완료 | 신버전 정상 활성화 |

---

## 9. 운영 및 테스트 검증 기준

### 자동화 테스트 (`packages/bodock_kernel/test/bodock_kernel_upgrade_test.dart`)
- `BodockModuleManager.isNewerVersion`: Major/Minor/Patch, `v` 접두사, `-beta` 프리릴리즈, `+buildNumber` 비교 검증
- `requiredSystemModuleIds`: 11종 Layer 1A 시스템 모듈 및 10종 IPC 서비스 등록 검증
- `second-layer` 위젯 테스트: 헤드리스/테스트 환경에서 외부 브라우저 크래시 없는 인앱 렌더링 검증

### 아키텍처 검증 체크리스트
- [ ] **버전 독립 조회**: 모듈을 `1.0.0` → `2.0.0`으로 업데이트한 뒤 `findModuleById(id)`가 최신 매니페스트와 고정 경로 `<root>/<id>`를 반환하는지 확인
- [ ] **5초 오프라인 폴백**: 네트워크 차단 또는 >5초 지연 프록시 환경에서 부팅 시 5초 이내에 기존 설치 모듈로 런처가 진입하는지 확인
- [ ] **Zip-Slip 차단**: `../escape.txt` 또는 `/abs/path` 엔트리가 포함된 `.bodock` 설치 시 `StateError`가 발생하고 `.staging_*`가 남지 않는지 확인
- [ ] **원자적 롤백**: 기존 설치 모듈이 있는 상태에서 손상된 번들로 업데이트 시도 시 기존 `<id>` 디렉터리가 무손상으로 유지되는지 확인
