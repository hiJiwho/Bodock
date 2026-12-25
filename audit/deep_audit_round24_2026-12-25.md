# Bodock 24차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `e1fd53c` (PR #326 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round24-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R24-01 (P3 → **Resolved**) — `packages/bodock_kernel/lib/src/ui/` 15개 파일 빈 `catch` 32건 → 0건 달성

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `bodock_tbp_package_io.dart` | 5건 | **0건** |
| `bodock_clock_timer_panel.dart` | 4건 | **0건** |
| `bodock_noise_audio_web.dart` | 3건 | **0건** |
| `bodock_pen_dock_file_saver_io.dart` | 3건 | **0건** |
| `bodock_module_launcher.dart` | 2건 | **0건** |
| `bodock_noise_meter_panel.dart` | 2건 | **0건** |
| `bodock_pen_dock_view.dart` | 2건 | **0건** |
| `bodock_search_panel.dart` | 2건 | **0건** |
| `bodock_team_scoreboard_panel.dart` | 2건 | **0건** |
| `bodock_video_player_panel.dart` | 2건 | **0건** |
| `bodock_bootstrap_host.dart` | 1건 | **0건** |
| `bodock_clock_chime_web.dart` | 1건 | **0건** |
| `bodock_module_sub_window_app.dart` | 1건 | **0건** |
| `bodock_tbp_capture_io.dart` | 1건 | **0건** |
| `bodock_tbp_close_diag_io.dart` | 1건 | **0건** |

> 점검 완료: `bodock_noise_audio_web.dart` `stop()`의 마이크 트랙 정지(`_stopStreamTracks`), `AudioNode.disconnect()`, `AudioContext.close()` 정리 순서 정상.

---

## 2. 잔여 티켓 (`BDK-R24-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R17-02 (최종 배치)** | P3 | `packages/bodock_kernel/lib/src/ui/` 대형 3개 파일 | `bodock_tbp_dhash_engine.dart`(57), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15) (총 96건). |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `dart analyze` (15개 UI 파일) → **오류·경고 0건** (기존 Flutter 3.47 `material.dart` deprecation `info` 9건만 존재)
- `packages/bodock_kernel`: `flutter test` (Round 20~24 5개 스위트) → **26/26 passed**
