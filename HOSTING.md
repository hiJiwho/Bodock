# Bo-dock · Codock 전체 도메인 & 호스팅 지도 (v0.9.7 정리본)

원칙: 정적/Flutter Web → **Cloudflare Pages / Workers Assets**, 프록시/API → **Workers Free**, 스토어·CDN·바이너리 → **GitHub Pages/Releases**, **Firebase Spark는 Auth/RTDB 전용**(Codock 호스팅 타깃은 `codock-by-jiwho` / `codock-edit-753210` 별도 운영).

## 1. 공식 도메인 매핑

| 도메인 | 역할 | 소스 / 타깃 | 비고 |
|---|---|---|---|
| `https://bodock.753210.xyz` | Bo-dock 공식 랜딩 + 독립 HTML 모듈(`/web-modules/meal/`, `/web-modules/msgdock/`) | `hosting/bodock` | 리다이렉트 없음 (`firebase.json` 자가 301 제거 완료) |
| `https://login.bodock.753210.xyz` | 통합 Google OAuth 로그인 포털 | `hosting/bodock-login` | `app=codock` / `scope=drive.appdata` 시 `drive.appdata` 전용 스코프 |
| `https://codock.753210.xyz` | Codock 웹 스튜디오 대표 도메인 | `Codock` (`codock-by-jiwho` / `codock-by-jiwho.web.app`) | 웹 로그인 필수 (`appDataFolder` 전용) |
| `https://edit.codock.753210.xyz` | Codock 에디터 별칭 도메인 | `Codock` (`codock-edit-753210`) | `codock.753210.xyz`와 동일 `dist` 서빙 |
| `https://fast.bodock.753210.xyz` | Bo-dock Flutter 웹 런처 (기본) | `hosting/bdo` (`bodock_fast`) | 앱/웹 내부 모듈은 Flutter 네이티브 실행 |
| `https://teacher.fast.bodock.753210.xyz` | 교사용 빠른 웹 런처 | `bodock_fast` (`?role=teacher`) | Flutter 기반 |
| `https://class.fast.bodock.753210.xyz` | 교실용 빠른 웹 런처 | `bodock_fast` (`?role=class`) | Flutter 전용 |
| `https://*.mod.bodock.753210.xyz` | 모듈 직링크 라우터 | `tools/cf_sites/mod_router/worker.js` | 급식/쪽지만 독립 HTML 서빙, 일반 모듈은 `fast.bodock.753210.xyz/?module=<id>` 302 리다이렉트 |
| `https://store.753210.xyz` | 모듈 스토어 CDN | `hiJiwho/Bodock-store` (GitHub Pages) | `registry.json` + `.BDM` 배포 |
| `https://teach.753210.xyz` | 교사 웹 콘솔 (`bodock_teacher_web`) | `apps/bodock_teacher_web` | 급식 호출·쪽지·CloudDock 관리 |
| `https://api.753210.xyz`, `https://comcigan.753210.xyz` | 프록시/API Worker | `tools/comcigan_worker` 등 | Workers Free |

## 2. 폐기 도메인 정책 (2026-12-19 확정)

- **`oobe.sys.mod.bodock.753210.xyz` 폐기**: OOBE는 Flutter 네이티브(`BodockOobeFallback`) 단일 경로로만 실행합니다.
- **`*.sys.mod.bodock.753210.xyz` 전체 폐기**: 시스템 모듈은 Pure Dart / 내부 API(IPC) 전용이며 외부 웹 페이지나 iframe을 띄우지 않습니다. 직링크 접근 시 `mod_router` Worker가 `HTTP 410 Gone (SYSTEM_MODULE_API_ONLY)`를 반환합니다.

## 3. 수동으로 진행해야 하는 DNS / Firebase / Cloudflare 작업

1. **Cloudflare DNS**:
   - `codock.753210.xyz` CNAME/A 레코드를 Firebase Hosting `codock-by-jiwho.web.app`에 연결.
   - `*.mod.bodock.753210.xyz` 와일드카드 라우트에 `tools/cf_sites/mod_router` Worker 바인딩 (`npx wrangler deploy` in `tools/cf_sites/mod_router`).
   - `oobe.sys.mod.bodock.753210.xyz` 및 구 개별 `*.sys.mod.bodock.753210.xyz` Worker/DNS 레코드 정리.
2. **Firebase Console**:
   - `codock-by-jiwho` Hosting 사이트 생성 후 `codock.753210.xyz` 커스텀 도메인 연결 및 `Codock`에서 `firebase deploy --only hosting:codock-by-jiwho,hosting:codock-edit-753210` 실행.
   - Firebase Authentication → Authorized domains에 `codock.753210.xyz`, `codock-by-jiwho.web.app`, `edit.codock.753210.xyz` 등록 확인.
   - `hosting/bodock-login` 및 `hosting/bodock` (신규 `/web-modules/meal/`, `/web-modules/msgdock/` 포함) 재배포.
