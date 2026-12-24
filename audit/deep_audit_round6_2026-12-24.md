# Bodock 6차 심층 감사 (Standalone / Web Standalone — Loop 8)

- **감사 일자**: 2026-12-24
- **기준 커밋**: `main` @ `1c580c8` (PR #297·PR #299 머지 직후)
- **감사 범위**:
  - `packages/bodock_kernel/lib/src/standalone/bodock_standalone_package.dart`
  - `packages/bodock_kernel/lib/src/standalone/bodock_bdm_package_reader.dart`
  - `packages/bodock_kernel/lib/src/standalone/bodock_standalone_runtime.dart`
  - `packages/bodock_kernel/lib/src/standalone/bodock_standalone_app.dart`
  - `apps/bodock_standalone/lib/main.dart`
  - `apps/bodock_standalone/lib/src/standalone_recent_store.dart`
  - `apps/bodock_standalone/lib/src/standalone_web_drop_web.dart`
- **제외 범위**: `apps/bodock_tools`, `hosting/`, Codock 파일, `meet.google.com`, SVG.

---

## 발견 티켓 요약

| ID | 심각도 | 위치 | 요약 | 이번 PR 반영 |
|---|---|---|---|---|
| **BDK-R6-01** | **P2** | `bodock_standalone_package.dart:260-335` | 원격 `.BDM` fetch(`client.send` 및 응답 스트림)에 타임아웃이 없어 미응답 서버·느린 스트림에서 영구 대기 가능 | 반영 |
| **BDK-R6-02** | **P3** | `bodock_standalone_package.dart:141-185` | `resolveBdmUri`가 URL userinfo(`https://user:pass@host/...`) 및 NUL 바이트(`\u0000`)를 허용해 출처 혼동/피싱·자격증명 노출 위험 | 반영 |
| **BDK-R6-03** | **P3** | `bodock_standalone_package.dart:279-297` | HTTP 리다이렉트(301/302/303/307/308) 응답 처리 시 `streamed.stream.drain<void>()`가 크기 제한 없이 본문을 모두 소비 | 반영 |
| **BDK-R6-04** | P3 | `bodock_standalone_app.dart:19-35` | `bodockSanitizeDiagnosticSource`가 비표준/공백 포함 URL fallback 시 쿼리/userinfo 마스킹을 보완할 여지 | 후속 검토 |
| **BDK-R6-05** | P3 | `standalone_web_drop_web.dart:70-94` | `FileReader.onAbort` 미처리 및 `onError` 직후 `onLoadEnd` 중복 콜백 가능성 | 후속 검토 |

---

## 상세 내용

### BDK-R6-01 (P2): 원격 BDM fetch 타임아웃 부재
- **문제**: `BodockStandaloneBdmSource.loadBytes()`의 원격 HTTP GET 및 스트림 청크 읽기에 `timeout`이 걸려 있지 않아, 느리거나 연결을 끊지 않는 서버에서 로딩 UI가 영구히 멈출 수 있음(사용자가 취소 버튼을 누르기 전까지 리소스 점유).
- **조치**: `kBodockRemoteBdmFetchTimeout`(30초, `timeout` 파라미터로 테스트/오버라이드 가능) 상수를 추가하고, `client.send(request)` 및 응답 본문 읽기에 타임아웃을 적용하여 초과 시 한국어 메시지와 함께 `E_BDM_FETCH_FAILED` 예외를 발생시킴.

### BDK-R6-02 (P3): `resolveBdmUri`의 URL userinfo 및 NUL 바이트 허용
- **문제**: `https://trusted.example.com@evil.example.com/demo.web.BDM` 같은 userinfo 포함 URL이 유효한 HTTPS URL로 통과되어 사용자 확인 화면에서 출처 혼동을 일으키거나 자격증명이 URL에 남을 수 있음. 또한 `\u0000` 포함 URL을 명시적으로 거부하지 않음.
- **조치**: `rawUrl`의 `\u0000` 포함 및 `resolved.userInfo.isNotEmpty`를 검사해 `E_BDM_INVALID_URL`로 즉시 거부.

### BDK-R6-03 (P3): 리다이렉트 응답 본문 무제한 drain
- **문제**: 302 등의 리다이렉트 응답에서 `await streamed.stream.drain<void>()`는 서버가 보내는 대용량 본문을 끝까지 읽고 버림.
- **조치**: 리다이렉트 응답 본문은 최대 64 KiB까지만 읽고 조기 중단하는 `_drainRedirectBodyBounded` 헬퍼(스트림 `subscription.cancel()`)로 교체.

---

## 이전 루프(Loop 5~7) 해소 확인
- **Sp10 UX 버그 2건 (PR #291, `546cfda`)**: 실패 BDM 최근 목록 미등록, Windows `OpenFileDialog` 투명 TopMost 소유자 Form 적용 완료.
- **Loop 6 (PR #297, `cb7e063`)**: ZIP 경로 순회/절대경로/NUL 차단(`E_BDM_UNSAFE_ENTRY_PATH`), 최근 실행한 BDM 상단 고정(Pin) 및 자동 삭제 보호 완료.
- **Loop 7 (PR #299, `1c580c8`)**: BDK-R5-01(EOCD 잉여 바이트/CD 범위 거부 + `_BoundedOutputStream` 스트리밍 상한 압축 해제), BDK-R5-02(하위 `manifest.json` 디렉터리 스코핑), 최근 목록 `uri.authority`(포트 포함) 구분 표시 완료.
