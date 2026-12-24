# Bodock 7차 심층 감사 (`audit/deep_audit_round7_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `bee37aa` (PR #308 머지 직후)
- **감사 범위**:
  - `apps/bodock_standalone/` + `packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart` (`BodockEvalPlugin`, `executeFunction`, `buildModuleWidget`)
  - `tools/pack_standalone_app.ps1`
  - `hosting/bodock-login/`, `hosting/boteach/`, `hosting/bdm/`, `hosting/bdo/`, `hosting/bodock-admin/`, `hosting/clouddock/connect/`

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 이번 PR 조치 |
|---|---|---|---|---|
| **BDK-R7-01** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart:744-760` | `executeFunction`이 예외 후 A/B 롤백에 성공해도 `_lastErrors.remove(resolvedId)`를 호출하지 않아 이전 실패 에러 메시지가 잔류 | 수정 완료 |
| **BDK-R7-02** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart:771-806` | `buildModuleWidget`이 인자 포함 `executeFunction` 실패(내부 롤백 1회 수행됨) 직후 무인자 `executeFunction()`을 재호출해 **이중 롤백(정상 슬롯 → 깨진 슬롯 복귀)** 가능 | 수정 완료 (`allowRollback` 파라미터) |
| **BDK-R7-03** | **P2** | `tools/pack_standalone_app.ps1:63-118` | `-Force` 시 `-BdmPath`/`-StandaloneDir`가 `-OutputDir` 내부에 있으면 삭제·복사 충돌/원본 유실 위험, `-OutputZip`이 `-OutputDir` 내부에 있으면 `Compress-Archive` 자기 참조 위험 | 수정 완료 (경로 포함 사전 차단) |
| **BDK-R7-04** | P3 | `packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart:287-325` | `BodockEvalPlugin.bodockNativePenCanvas` / `bodockNativeWebView`의 `controllerId`가 `callerModuleId`로 네임스페이스되지 않아 다중 모듈 간 컨트롤러/`webviewMessage` 이벤트 충돌 가능 | 후속 검토 |
| **BDK-R7-05** | P3 | `hosting/clouddock/.well-known/assetlinks.json`, `.github/workflows/deploy-web.yml` | `assetlinks.json` SHA-256 플레이스홀더 및 `deploy-web.yml`의 `jiwhosboardest` 호스팅 타깃 배포 누락(시크릿/승인 필요) | 운영 후속 |

---

## 상세 내용 및 수정 사항

### BDK-R7-01 (P2): A/B 롤백 성공 후 `_lastErrors` 잔류
- **조치**: `BodockEvcRuntime.executeFunction`에서 `abStore.rollback(resolvedId)` 이후 재실행이 성공하면 `_lastErrors.remove(resolvedId)`를 호출해 상태 불일치를 제거.

### BDK-R7-02 (P2): `buildModuleWidget`의 무인자 재시도 시 이중 롤백 위험
- **조치**: `executeFunction`에 `bool allowRollback = true`를 추가하고, `buildModuleWidget`이 이미 롤백을 시도했거나 첫 호출 실패 후 무인자 폴백을 실행할 때 `allowRollback: false`를 전달해 정상 복구 슬롯에서 다시 깨진 슬롯으로 뒤집히지 않도록 차단.

### BDK-R7-03 (P2): `tools/pack_standalone_app.ps1` 경로 중첩(Self-Deletion / Self-Zip) 방어 부재
- **조치**: `[System.IO.Path]::GetFullPath()` 정규화 비교 헬퍼(`Test-PathInsideDirectory`)를 추가해 `-BdmPath`, `-StandaloneDir`, `-StandaloneZip`, `-OutputZip`이 `-OutputDir` 내부에 위치할 경우 즉시 명확한 오류로 중단.

---

## 점검 후 정상 확인 항목 (오탐 배제)
- `hosting/bodock-login/index.html:351` (`loginDesc.innerHTML`): 정적 리터럴 문자열만 사용.
- `hosting/bodock-login/index.html:578` (`postMessage`): `isAllowedRedirectOrigin()`이 `parsed.origin`(문자열) 또는 `null`을 반환해 origin 제한 정상 동작.
- `hosting/clouddock/connect/index.html`: `setStatus()` 호출부에서 외부/예외 문자열에 `escapeHtml(...)` 적용 확인.
- `BodockEvalPlugin.bodockNativeWebView` / `bodockEmbedModule`: `BodockPermissionGuard.enforce(...)` 적용 확인.
