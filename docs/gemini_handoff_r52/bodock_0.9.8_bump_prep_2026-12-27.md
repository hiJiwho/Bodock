# Bodock 0.9.8 버전 범프 준비 목록 (비-워크플로 / 워크플로 분리) — 2026-12-27

> 사용자 확정: "보독코독 둘 다 0.9.8로" — 리눅스 빌드 PR 이후 `0.9.8` 범프 + `hiJiwho/Bodock-releases` Latest를 `v0.9.8`로.
> 기준: `main@d58b2bf` (R47 머지). **아직 수정·PR 없음(준비 목록만).**
> ⚠️ **워크플로 파일(.github/workflows/build.yml)은 GitHub App 토큰의 `workflows` 권한 부재로 push 불가** → 아래 §B는 워크플로 권한 확보 후에만 가능. §A(비-워크플로)만으로 범프하면 매니페스트·릴리스 태그가 v0.9.7로 남아 불일치 → **A+B를 같은 PR(또는 연속 PR)로 함께 해야 함**.

## A. 비-워크플로 (push 가능) — 0.9.7 → 0.9.8
| 파일 | 위치 | 현재 | 변경 |
| --- | --- | --- | --- |
| `apps/bodock_class/pubspec.yaml` | L4 | `version: 0.9.7+0` | `0.9.8+0` |
| `apps/bodock_standalone/pubspec.yaml` | L4 | `version: 0.9.7+0` | `0.9.8+0` |
| `packages/bodock_kernel/pubspec.yaml` | L3 | `version: 0.9.7` | `0.9.8` |
| `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` | L404 | `this.kernelVersion = '0.9.7'` | `'0.9.8'` |
| `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` | L1318–1319 | `kBodockAppVersion = '0.9.7'` / `kernelVersion = '0.9.7'` | `'0.9.8'` |
| `packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart` | L430, 433–434 | `kBodockAppVersion`/`kernelVersion` `'0.9.7'` | `'0.9.8'` |
| `packages/bodock_kernel/lib/src/runtime/bodock_root_module_manifest.dart` | L31 | `rootVersion: '0.9.7'` | `'0.9.8'` |
| `hosting/bdo/kernel/version.json` | L2, L5 | `"latestVersion": "0.9.7"` + releaseNotes | `0.9.8` + v0.9.8 노트 |
| `apps/bodock_standalone/windows/runner/Runner.rc` | L72 | `VERSION_AS_STRING "0.9.7.0"` (fallback) | `"0.9.8.0"` (기능 식별자 `Bo-dock` 등은 불변) |
| 문서 | `HOSTING.md:1`, `apps/bodock_standalone/README.md:66` 등 | v0.9.7 표기 | 선택(문서 동기화) |
| 테스트 | `packages/bodock_kernel/test/*` 등 10+ 파일, 43곳 `0.9.7` | — | 새 버전 상수와 맞춰 갱신 필요(특히 `bodock_kernel_update_service_test.dart`, `bodock_standalone_modularization_test.dart`, `tbp_and_rename_dialog_inline_validation_test.dart`, `clouddock_tbp_link_dialog_and_fallback_test.dart`, `bodock_windows_close_and_widget_regression_test.dart`, `bodock_v7_1_silent_update_sdk_test.dart`, `bodock_classroom_auth_sse_and_root_bootstrap_test.dart`, `bodock_sdk_version_docs_parity_test.dart`, `bodock_097_bugfix_bundle_test.dart`, `bodock_v8_0_special_room_cloud_test.dart` + `apps/bodock_class/test/home_widget_picker_bdm_test.dart`) |
| (해제됨) `deploy-web.yml` | — | 금지 해제되었으나 워크플로 파일 | 워크플로 권한 필요 |

- `apps/bodock_class/windows/runner/Runner.rc` 본체는 FLUTTER_VERSION 매크로 기반 + fallback `0.7.1.0` → 손대지 않음(식별자 보존).

## B. 워크플로 (⚠️ `workflows` 권한 필요) — `build.yml`의 v0.9.7 문자열 (9곳)
| 줄(현재 d58b2bf) | 현재 |
| --- | --- |
| L484 | `"version": "v0.9.7",` (release-manifest.json) |
| L497 | `RELEASE_TAG: v0.9.7` (Bodock-releases v 태그) |
| L498–499 | `RELEASE_TITLE/NOTES: "Bodock v0.9.7 Beta (...)"` |
| L538–539 | Latest 제목/노트 `v0.9.7` (Bodock-releases) |
| L561 | `echo "Creating release ... (keeping v0.9.7 as Latest)."` |
| L576–577 | Latest 제목/노트 `v0.9.7` (hiJiwho/Bodock) |
- 주의: 위 표는 **리눅스 패치(`evidence/bodock_linux_workflow_patch_2026-12-27.patch`) 적용 후**에는 줄 번호가 +126줄 이동해 있음 — `v0.9.7` 문자열 검색으로 수정할 것.
- `RELEASE_TAG: latest`는 그대로(롤링 latest 자산 갱신), 새 버전 태그 `v0.9.8`을 Latest로 올리려면 `gh release edit v0.9.8 --latest`가 되도록 `gh release create ... --latest` 경로가 쓰이며, 기존 `latest` 태그 릴리스는 `--latest=false`로 만든다(현재 코드 그대로 v 태그에 `--latest`, latest 태그에 `--latest=false`).
- 릴리스 노트에 Linux ZIP 항목 추가는 리눅스 패치에 이미 포함됨.

## C. 범프 후 확인 절차
1. 버전 범프 PR CI 5/5 → squash merge → main CI 6/6(리눅스 잡 포함 시 7잡).
2. `hiJiwho/Bodock-releases`·`hiJiwho/Bodock`의 `v0.9.8` 릴리스가 Latest인지, `release-manifest.json`의 version=v0.9.8·commit=머지 SHA·자산 목록(리눅스 포함) 확인.
