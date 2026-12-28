# Bo-dock · Codock 전체 도메인 & 호스팅 지도 (v0.9.8 정리본)

원칙: 정적/Flutter Web → **Cloudflare Pages / Workers Assets**, 프록시/API → **Workers Free**, 스토어·CDN·바이너리 → **GitHub Pages/Releases**, **Firebase Spark는 Auth/RTDB 전용**(Codock 호스팅 타깃은 `codock-by-jiwho` / `codock-edit-753210` 별도 운영).

## 1. 공식 도메인 매핑

| 도메인 | 역할 | 소스 / 타깃 | 비고 |
|---|---|---|---|
| `https://bodock.753210.xyz` | Bo-dock 공식 랜딩 + 독립 HTML 모듈(`/web-modules/meal/`, `/web-modules/msgdock/`) | `hosting/bodock` | 리다이렉트 없음 (`firebase.json` 자가 301 제거 완료) |
| `https://login.bodock.753210.xyz` | 통합 Google OAuth 로그인 포털 | `hosting/bodock-login` | `app=codock` / `scope=drive.appdata` 시 `drive.appdata` 전용 스코프 |
| `https://codock.753210.xyz` | Codock 웹 스튜디오 대표 도메인 | `Codock` (`codock-by-jiwho` / `codock-by-jiwho.web.app`) | 웹 로그인 필수 (`appDataFolder` 전용) |
| `https://edit.codock.753210.xyz` | Codock 에디터 별칭 도메인 | `Codock` (`codock-edit-753210`) | `codock.753210.xyz`와 동일 `dist` 서빙 |
| `https://fast.bodock.753210.xyz` | Bo-dock Flutter 웹 런처 (기본) | Firebase `bodock-class-753210` (`apps/bodock_class` Flutter 웹 빌드) | `hosting/bdo`는 구 간이 런처(`→ fast.bodock.753210.xyz` 301) |
| `https://teacher.fast.bodock.753210.xyz` | 교사용 빠른 웹 런처 | Firebase `bodock-by-jiwho` (`?role=teacher`) | Flutter 기반 |
| `https://class.fast.bodock.753210.xyz` | 교실용 빠른 웹 런처 | Firebase `bodock-by-jiwho` (`?role=class`) | Flutter 전용 |
| `https://*.mod.bodock.753210.xyz` | 모듈 직링크 라우터 | Worker `bodock-mod-router` (`tools/cf_sites/mod_router/worker.js`) | 직링크 22호스트(급식/쪽지 HTML 302, 일반은 `fast.bodock.753210.xyz/?module=<id>` 302), `*.sys.mod` 21 + `neis.basic.all` = HTTP 410 톰스톤(`SYSTEM_MODULE_API_ONLY` / `DEPRECATED_SYSTEM_HOST`) |
| `https://store.753210.xyz` | (폐기) 구 모듈 스토어 CDN | Worker 삭제 · DNS **NXDOMAIN** | 모듈 스토어는 `https://hijiwho.github.io/Bodock-store/` (GitHub Pages)에서 서빙 — `docs/INSTALLERS_DEPLOY.md` §9와 동일 |
| `https://teach.753210.xyz` | 교사 웹 콘솔 / 교사 역할 호스트 | Firebase `bodock-class-753210` | 앱 코드(`bodock_module.dart`)가 `teach` 호스트로 교사 역할을 판별하므로 `fast` 통합 보류 |
| `https://comcigan.753210.xyz` 등 comcigan 2호스트 | (폐기) 컴시간 JSON API 프록시 | Worker 삭제 · DNS **NXDOMAIN** | 시간표 API는 `https://bodock.753210.xyz/api/comcigan/*` (Firebase Functions v2 `comcigan`, 프로젝트 `jiwhosboardest`, `asia-northeast3`)로 통합. Functions 미배포(404) 시 앱이 오프라인 캐시로 폴백 (`docs/INSTALLERS_DEPLOY.md` §9) |
| `https://timetable.753210.xyz` | (폐기) 시간표 JSON API Worker | Worker 삭제 · DNS **NXDOMAIN** | 시간표 API는 `https://bodock.753210.xyz/api/comcigan/*` (Firebase Functions v2 `comcigan`, 프로젝트 `jiwhosboardest`, `asia-northeast3`)로 통합. Functions 미배포(404) 시 앱이 오프라인 캐시로 폴백 (`docs/INSTALLERS_DEPLOY.md` §9) |

## 2. 폐기 도메인 정책 (2026-12-19 확정)

- **`oobe.sys.mod.bodock.753210.xyz` 폐기**: OOBE는 Flutter 네이티브(`BodockOobeFallback`) 단일 경로로만 실행합니다.
- **`*.sys.mod.bodock.753210.xyz` 전체 폐기 (21호스트) + `neis.basic.all.mod.bodock.753210.xyz` 폐기**: 시스템 모듈은 Pure Dart / 내부 API(IPC) 전용이며 외부 웹 페이지나 iframe을 띄우지 않습니다. 직링크 접근 시 `bodock-mod-router` Worker가 `HTTP 410 Gone` (`SYSTEM_MODULE_API_ONLY` / `DEPRECATED_SYSTEM_HOST`) 톰스톤을 반환합니다.

## 3. Cloudflare 배포 상태 (2026-12-19 KST)

- **43개 Workers Custom Domain 바인딩 완료**: `bodock-mod-router`에 22개 기본 직링크 호스트(`neis.basic.all` 포함) + 21개 `*.sys.mod` 톰스톤 호스트를 개별 Workers Custom Domain으로 연결했습니다.
- **와일드카드 라우트 미사용**: Cloudflare 무료 Universal SSL이 다단계 서브도메인(`*.mod.bodock.753210.xyz` 등)을 지원하지 않아 와일드카드 대신 개별 Custom Domain을 사용하며, 추후 ACM(Advanced Certificate Manager) 도입 시 재검토합니다.
- **sys 톰스톤 정리 계획**: `*.sys.mod` 21호스트와 `neis.basic.all` 410 톰스톤은 30~60일 경과 후 DNS/Custom Domain에서 일괄 정리합니다.
- **유지 중인 Worker (2026-12-27 갱신)**:
  1. `bodock-mod-router` (모듈 직링크 302 및 폐기 호스트 410 톰스톤)
- **삭제된 Worker — 도메인 DNS NXDOMAIN** (`docs/INSTALLERS_DEPLOY.md` §9와 동일):
  - `bodock-comcigan-api` (`comcigan.753210.xyz` 등) — 삭제
  - `bodock-mod-first-timetable` (`timetable.753210.xyz`) — 삭제
  - `bodock-mod-sys-store` (`store.753210.xyz`) — 삭제. 모듈 스토어는 `https://hijiwho.github.io/Bodock-store/` 에서 서빙
  - 백엔드 API는 Firebase Functions(`/api/bdm-cloud`, `/api/comcigan`, `/api/auth`)로 통합됐고, Functions 미배포(404) 시 클라이언트는 오프라인 캐시·한국어 안내로 폴백합니다.

## 4. 남은 수동 작업

1. **`store.753210.xyz` 전환 완료 (2026-12-27)**: `store.753210.xyz` 는 DNS NXDOMAIN(Worker 삭제)이며 모듈 스토어는 `https://hijiwho.github.io/Bodock-store/` (GitHub Pages)에서 서빙합니다.
2. **`lg-gram-17-2019.753210.xyz` 정리**: DNS 레코드는 2026-12-19 삭제 완료되었으며, Cloudflare Tunnel 자체는 Zero Trust 대시보드에서 별도 삭제 필요.
3. **Firebase 사이클 정리 항목**:
   - Firebase 커스텀 도메인 4개(`all.mod`, `class.mod`, `student.mod`, `teacher.mod`) 정리.
   - 죽은 도메인 `bst.ho.is-a.dev`, `boardest.jiwho.is-a.dev` 제거 및 `bdm` 301 리다이렉트 정리.
4. **보류 항목 (사전 검증 후 진행)**:
   - `teach.753210.xyz → fast.bodock.753210.xyz` 및 `login.753210.xyz → login.bodock.753210.xyz` 301 전환은 Google OAuth 승인 리디렉션 URI · Firebase Auth 승인 도메인 확인과 앱 코드(`bodock_module.dart`의 `teach` 호스트 판별) 수정 완료 후로 보류.

## 5. 앱 내부 `*.web.app` 기본화 정책 & OAuth 콘솔 설정 범위 (감사 P1)

- **단일 상수 테이블**: 앱 코드(`packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_teacher_web`)의 모든 기본 도메인은 `packages/bodock_kernel/lib/src/runtime/bodock_domains.dart`의 `BodockDomains`로 일원화하며, 기본값은 Firebase Hosting `*.web.app`을 사용합니다.
  - 포털/독립 HTML 모듈: `https://bodock.web.app` (외부 별칭 `bodock.753210.xyz`)
  - Flutter 웹 런처: `https://bodock-class-753210.web.app` (외부 별칭 `fast.bodock.753210.xyz`, `teach.753210.xyz`)
  - 통합 OAuth 포털: `https://bodock-login.web.app` (외부 별칭 `login.bodock.753210.xyz`)
  - 단축 CDN / sysmod / 커널 버전: `https://bdo.web.app` (외부 별칭 `bdo.753210.xyz`)
  - 컴시간 JSON API 프록시: `https://bodock.753210.xyz/api/comcigan/*` (Firebase Functions v2 `comcigan` — 프로젝트 `jiwhosboardest`, `asia-northeast3`, Firebase Hosting `/api/comcigan/**` rewrite. 구 `comcigan.753210.xyz` Cloudflare Worker는 폐기·DNS NXDOMAIN)
- **하드코딩 방지 가드**: `packages/bodock_kernel/test/bodock_domains_guard_test.dart`가 `bodock_domains.dart` 외의 앱/커널 Dart 코드에서 `753210.xyz` 또는 `https://*.web.app` URL이 직접 하드코딩되지 않도록 검증합니다.
- **Google Cloud Console / Firebase Console 수동 설정 필요 항목 (`bodock-login-753210.web.app` 전환 시)**:
  - 현재 `.firebaserc`의 활성 호스팅 타깃은 `bodock-login` (`https://bodock-login.web.app`)이며, `hosting/bodock-login/index.html`은 `authDomain: bodock-4e0af.firebaseapp.com`으로 Firebase Auth Google OAuth를 수행합니다.
  - 추후 `bodock-login-753210.web.app`을 OAuth 포털로 사용하려면 콘솔에서 다음 설정이 선행되어야 합니다(코드만으로 적용 불가):
    1. Firebase Hosting 사이트 `bodock-login-753210` 생성 및 `.firebaserc` 타깃 연결
    2. Firebase Console → Authentication → Settings → **승인된 도메인(Authorized domains)**에 `bodock-login-753210.web.app` 추가
    3. Google Cloud Console → APIs & Services → Credentials → OAuth 2.0 Client ID에 **승인된 JavaScript 원본**(`https://bodock-login-753210.web.app`) 및 **승인된 리디렉션 URI**(`https://bodock-login-753210.web.app/__/auth/handler`, `authDomain` 유지 시 `https://bodock-4e0af.firebaseapp.com/__/auth/handler`) 등록
    4. `tools/cloud_auth_worker`의 `ALLOWED_ORIGINS` 및 `.github/workflows/deploy-web.yml`의 검증 grep(`bodock-login.web.app`) 동기화
