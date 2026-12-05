# Launcher3 Flutter (Verbatim AOSP Java/Kotlin Engine)

Google AOSP **Launcher3**의 핵심 Java/Kotlin 엔진을 **수정 없이 원본 그대로(Byte-for-byte Verbatim)** 이식하고, **Flutter UI**와 연결해 **Android · macOS · Windows** 3대 플랫폼에서 동작하도록 구성한 런처 프로젝트입니다.

## 아키텍처 개요

```text
Flutter UI (Android / macOS / Windows)
  ├── Android  ──▶ MethodChannel("com.launcher3.flutter/engine")
  │                  └── LauncherEngine (Java) ──▶ Verbatim AOSP Engine (aosp-src/) + Android SDK
  └── Desktop  ──▶ stdio JSON-RPC (java -jar launcher3-engine.jar --stdio)
                     └── LauncherEngine (Java) ──▶ Verbatim AOSP Engine (aosp-src/) + JVM Shims
```

### 1. 원본 그대로(Verbatim) 유지되는 AOSP Launcher3 엔진 (`engine/aosp-src/`)
업스트림 AOSP `Launcher3` 커밋 `2663cf0`에서 추출한 13개 핵심 엔진 파일을 **단 한 글자도 수정하지 않고** 그대로 사용하며, 매 CI 실행마다 SHA-256 체크섬(`engine/aosp-checksums.sha256`)으로 무결성을 검증합니다.

- `GridOccupancy.java` — 2D 셀 점유 추적 및 빈 영역 탐색
- `CellAndSpan.java` — 셀 좌표 및 스팬 기본 모델
- `IntArray.java`, `IntSet.java` — 워크스페이스 화면 순서 및 정수 집합
- `LabelComparator.java` — 로케일 기반 앱 이름 정렬
- `Thunk.java` — 패키지 가시성 어노테이션
- `CellPosMapper.java` — 모델 ↔ 프리젠터 및 핫시트 좌표 매핑
- `CellLayoutLayoutParams.java` — 셀 레이아웃 및 임시 리오더 좌표
- `ReorderAlgorithm.java` — 드래그 중 아이콘 밀어내기/스왑/빈 공간 배치 엔진
- `ItemConfiguration.kt`, `ReorderParameters.kt`, `ViewCluster.kt` — 클러스터 엣지 탐색 및 스냅샷 복구
- `FolderGridOrganizer.java` — 폴더 동적 그리드 크기 계산 및 2×2 미리보기 배치

### 2. 헤드리스 공통 계층 (`engine/common-src/`)
- `LauncherEngine.java`: Android와 Desktop JVM이 공유하는 JSON-RPC 엔진 파사드
- `CellLayout.java`, `ItemInfo.java`, `FolderInfo.java`, `DeviceProfile.java`, `LauncherSettings.java`

### 3. 기능 범위
- **홈 워크스페이스 & 핫시트 독**: AOSP `GridOccupancy` / `ReorderAlgorithm` 기반 멀티 페이지 드래그 앤 드롭 배치
- **폴더**: AOSP `FolderGridOrganizer` 기반 폴더 생성 및 2×2 미리보기
- **웹사이트 기반 위젯 & 바로가기**: `AppWidgetHost` 대신 크로스플랫폼 웹 위젯 카드(`2×1`, `2×2`, `4×1`, `4×2` 리사이즈 지원) 및 웹 바로가기 지원
- **All Apps 서랍**: Android `PackageManager` + AOSP `LabelComparator` 정렬 + 실시간 검색
- **제외 / 향후 여정**: 최근 앱 화면(Quickstep)은 제외, 알림 배지(`NotificationListenerService`) 및 자체 로컬 바로가기는 로드맵(`ROADMAP.md`)에 반영

## 빌드 방법

### AOSP 엔진 JAR (macOS / Windows용)
```bash
cd engine
gradle test fatJar
java -jar build/libs/launcher3-engine.jar --self-test
```

### Android APK
```bash
flutter build apk --release
```

### macOS / Windows
```bash
flutter build macos --release
flutter build windows --release
```
GitHub Actions(`.github/workflows/build.yml`)에서 Android APK, macOS `.app`, Windows 릴리스 번들 및 `launcher3-engine.jar`가 자동으로 빌드됩니다.
