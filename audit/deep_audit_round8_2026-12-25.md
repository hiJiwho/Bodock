# Bodock 8차 심층 감사 (`audit/deep_audit_round8_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `96b56a7` (PR #309 머지 직후, PR #310 대기 중)
- **중점 범위**:
  1. `~/Codock` (읽기 전용)의 모든 `bodockCallSync` / `bodockCall` / `_bodockSync` / `_bodockIpcCall` 호출 전수 대조 ↔ `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart`
  2. `apps/bodock_standalone`, `packages/bodock_kernel`, `hosting/` 잔여 P1/P2 점검

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R8-01** | **P2** | `sdk/flutter-logic-codegen.ts:1597` ↔ `bodock_root_bridge.dart` | Codock이 `bodockCallSync('module.open', {'moduleId': ...})`를 호출하지만 `BodockRootBridge`는 `app.open` / `openModuleApp`만 비동기로 지원해 항상 `Unknown bridge action: module.open` 실패 | **이번 PR 수정** (`invokeBridge`·`invokeBridgeSync` 양쪽에 `module.open` 추가, 권한·외부 티어 자기 모듈 제한 유지) |
| **BDK-R8-02** | **P2** | `sdk/flutter-logic-codegen.ts:2176,2184,2192` ↔ `bodock_root_bridge.dart:1586` | Codock이 `_bodockIpcCall('kv.get'\|'kv.set'\|'kv.remove', ...)`를 통해 `ipc.call`로 KV를 호출하지만, `kv.*`는 `invokeBridge` 최상위 액션에만 있고 IPC 채널로 등록되지 않아 실패 | **이번 PR 수정** (`ipc.call` 내부에서 `kv.get`/`kv.set`/`kv.remove`를 내장 KV 핸들러로 위임) |
| **BDK-R8-03** | P2 | `sdk/ir-core.ts:1708` ↔ `bodock_root_bridge.dart` | `bodockCallSync('clipboard.write', ...)` 누락 | **PR #310**에서 수정 완료 (머지 대기) |
| **BDK-R8-04** | P3 | `hosting/clouddock/.well-known/assetlinks.json`, `.github/workflows/deploy-web.yml` | SHA-256 플레이스홀더, `jiwhosboardest` 호스팅 배포 누락 (키·승인 필요) | 운영 후속 |

---

## Codock ↔ `BodockRootBridge` 전수 대조표

| Codock 위치 | 호출 | `BodockRootBridge` 핸들러 | 상태 |
|---|---|---|---|
| `sdk/ir-core.ts:1752` | `bodockCallSync('bridge.hostMode', '{}')` | `invokeBridgeSync` `case 'bridge.hostMode'` | ✅ 일치 |
| `sdk/flutter-logic-codegen.ts:2152` | `bodockCallSync('toast.show', ...)` | `invokeBridgeSync` `case 'toast.show'` | ✅ 일치 |
| `sdk/flutter-logic-codegen.ts:1604` | `_bodockSync('event.emit', ...)` | `invokeBridgeSync` `case 'event.emit'` | ✅ 일치 |
| `sdk/ir-core.ts:1708` | `bodockCallSync('clipboard.write', ...)` | PR #310 (`invokeBridgeSync` `case 'clipboard.write'`) | ✅ #310 반영 |
| `sdk/flutter-logic-codegen.ts:1597` | `_bodockSync('module.open', ...)` | `invokeBridge` & `invokeBridgeSync` `case 'module.open'` | ✅ **BDK-R8-01** 수정 |
| `sdk/flutter-logic-codegen.ts:2176,2184,2192` | `_bodockIpcCall('kv.set'\|'kv.get'\|'kv.remove', ...)` | `ipc.call` → 내장 `kv.*` 위임 | ✅ **BDK-R8-02** 수정 |
| `sdk/ir-core.ts:1021,1029,1038` | `bodockCall('ipc.call', { channel: 'cloud-core.*' })` | `invokeBridge` `case 'ipc.call'` → `callIpc` | ✅ 일치 |
| `sdk/ir-core.ts:1049` | `bodockCall('ipc.call', { channel: 'sys-tbp.*' })` | `invokeBridge` `case 'ipc.call'` → `callIpc` | ✅ 일치 |
