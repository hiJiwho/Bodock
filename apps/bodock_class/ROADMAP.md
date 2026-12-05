# Launcher3 Flutter Roadmap (구현 여정)

이 프로젝트는 AOSP `Launcher3`의 **원본 Java/Kotlin 엔진(`engine/aosp-src/`)**을 수정 없이 그대로 유지한 채, Flutter 멀티플랫폼(Android / macOS / Windows) 런처로 단계적으로 확장해 나가는 로드맵을 따릅니다.

## 1단계: 현재 구현 완료 (Verbatim Engine + Multi-Platform Flutter)
- [x] **원본 AOSP Launcher3 엔진 13종 무수정 직이식 (`engine/aosp-src/`)**
  - `GridOccupancy`, `ReorderAlgorithm`, `ViewCluster`, `ItemConfiguration`, `ReorderParameters`, `CellLayoutLayoutParams`, `CellPosMapper`, `FolderGridOrganizer`, `LabelComparator`, `CellAndSpan`, `IntArray`, `IntSet`, `Thunk`
  - SHA-256 무결성 검증 (`engine/aosp-checksums.sha256`)
- [x] **플랫폼 브리지 연결**
  - Android: `MethodChannel("com.launcher3.flutter/engine")` + `MethodChannel("com.launcher3.flutter/bridge")` + `CATEGORY_HOME`
  - macOS / Windows: JVM `launcher3-engine.jar --stdio` JSON-RPC 통신
- [x] **멀티 페이지 홈 / 드래그 리오더 / 위젯 리사이즈 / 폴더 / 핫시트 / All Apps**
- [x] **웹사이트 기반 위젯 (`WebWidgetCard`) 및 웹사이트 바로가기**
- [x] **GitHub Actions 3대 플랫폼 자동 빌드 (`build.yml`)**

## 2단계: 구현 예정 (여정)
- [ ] **알림 배지(Notification Badges)**
  - UI 슬롯(`LauncherItem.badgeCount`, `LauncherIcon` 배지 UI) 및 엔진 RPC(`setBadgeCount`) 준비 완료
  - Android `NotificationListenerService` Java 구현 및 실시간 배지 카운트 스트리밍 추가 예정
- [ ] **자체 바로가기(Custom Local Shortcuts)**
  - 현재 웹사이트 URL로 구현된 바로가기를 딥링크, 로컬 스크립트, 파일/앱 실행 바로가기까지 확장
- [ ] **임베디드 웹뷰(Embedded WebView) 위젯**
  - 위젯 카드 내부에서 실제 웹페이지를 실시간 렌더링하도록 플랫폼 WebView 연동
- [ ] **워크스페이스 영구 저장**
  - `LauncherEngine` 상태 직렬화 및 로컬 DB 영속화
- [ ] **데스크톱(macOS / Windows) 설치 앱 자동 인덱싱**
  - macOS `/Applications`, Windows 시작 메뉴 앱 목록 자동 조회

> 참고: 최근 앱(Recents / Quickstep) 화면은 시스템 권한(`priv-app`) 제약으로 제외되었습니다.
