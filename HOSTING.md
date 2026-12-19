# Bo-dock 호스팅 지도 (0원 우선)

원칙: 정적/Flutter Web → **Cloudflare Pages**, 프록시/API → **Workers Free**, 스토어·CDN·바이너리 → **GitHub Pages/Releases (+jsDelivr)**, **Firebase Spark는 Auth/RTDB 전용**(Hosting 사용 중단, 대역폭 10GB/월·저장 10GB 한도 회피).

## 사이트 매핑

| 사이트 | 소스 | 플랫폼 | 도메인(목표) | 무료 한도 / 비고 |
|---|---|---|---|---|
| 랜딩 | `hosting/bodock` | CF Workers Assets(`tools/cf_sites/bodock_landing`) → Pages 이전 가능 | bodock.753210.xyz | 정적 요청 무제한, 파일 20k개·25MiB/파일 |
| 웹 런처 | `hosting/bdo` | CF (`tools/cf_sites/bodock_fast`) | bdo.753210.xyz | 〃. `pdf-pen/`는 PDF.js(CDN) 사용 |
| 로그인 | `hosting/bodock-login` | CF (`bodock_login`) | login.bodock.753210.xyz | 〃 (타 작업자 소유) |
| 웹모듈(기존 JS) | `hosting/bdm` | CF (`bodock_mod`) | bdm.753210.xyz | 〃 (타 작업자 소유) |
| **모듈별 Flutter Web** (모듈당 1사이트) | `tools/web_modules` → `out/<tier>-<id>/` | **CF Pages** 프로젝트 `bodock-mod-<tier>-<id>` | `<id>.mod.753210.xyz` (또는 `*.pages.dev`) | Pages 무료: 500 빌드/월(직접 업로드는 무관), 프로젝트 100개, 사이트당 20k파일, 대역폭 무제한. 초기 로딩 느림(CanvasKit ~2MB) 허용 |
| CloudDock 연결 | `hosting/clouddock` | CF Pages | connect.753210.xyz | 정적. `assetlinks.json` 플레이스홀더 교체 필요 |
| Boteach(Mock) | `hosting/boteach` | **폐기 예정** → `teach.753210.xyz`(bodock_teacher_web, CF Pages) | teach.753210.xyz | Mock이므로 신규 배포 금지 |
| 관리자 | `hosting/bodock-admin` | CF Pages + 인증 필수 | admin.753210.xyz | 타 작업자 소유 |
| 스토어/CDN | `Bodock-store` | **GitHub Pages** + jsDelivr | store.753210.xyz | Pages 1GB/사이트, 대역폭 100GB/월(소프트) |
| 릴리즈/설치파일 | `Bodock-releases` | **GitHub Releases** (공개 저장소 `hiJiwho/Bodock-releases`) | github.com/hiJiwho/Bodock-releases/releases/latest | 파일당 2GiB, 대역폭 무제한(공정사용) |
| 프록시/API | `tools/comcigan_worker` 등 | **Workers Free** | api.753210.xyz, comcigan.753210.xyz | 10만 요청/일, CPU 10ms/요청, KV 쓰기 1k/일 → 무상태 설계 |
| 인증·실시간 DB | Firebase (`jiwhosboardest`) | **Firebase Spark** (Auth/RTDB만) | — | RTDB 동시접속 100, 저장 1GB, 다운로드 10GB/월. Firestore/Hosting/Functions 사용 금지 |

## 배포 방법
- 모듈 사이트: `tools/web_modules/build_web_module.sh <first|sys> <id>` → `npx wrangler pages deploy out/<tier>-<id> --project-name bodock-mod-<tier>-<id>`
- 구 도메인 `*.web.app`(Firebase Hosting)은 점진 폐기, `Bodock/firebase.json`의 hosting 타깃은 301 리다이렉트만 유지.
- 정리 이력: `hosting/bdo/_deprecated/`에 sys-hwp·sys-tbp·sys-ppt-overlay 번들, 구 레지스트리, 구 pdf-pen 보관.

## 시스템 모듈 전용 도메인 (`*.sys.mod.bodock.753210.xyz`)

레지스트리(`hosting/bodock/registry.json`, `hosting/bodock/store/registry.json`, `hosting/bdo/sysmod/registry.json`)의 각 시스템 모듈 엔트리에는 `webUrl` 필드로 전용 도메인이 명시되어 있으며, `BodockModuleManifest.resolveWebModuleUrl()` 및 시스템 iframe 뷰가 이를 우선 사용합니다.

기존 13개 시스템 모듈은 `tools/deploy_0400.sh`의 병렬 `wrangler deploy`(`tools/web_modules/out/sys-<id>/wrangler.toml`)로 개별 Worker에 배포되며, 통합 와일드카드 호스트 설정 템플릿은 `tools/cf_sites/sysmod_host/wrangler.toml`(`bodock-sysmod-host`)에 보관되어 있습니다.

| 모듈 ID | 전용 도메인 (`webUrl`) | 서빙 대상 (Worker / 빌드 산출물) | 상태 |
|---|---|---|---|
| `auth` | `https://auth.sys.mod.bodock.753210.xyz` | `sys-auth` Worker (`tools/web_modules/out/sys-auth`) | 정상 (`main.dart.js` 200) |
| `class-messaging` | `https://class-messaging.sys.mod.bodock.753210.xyz` | `sys-class-messaging` Worker (`tools/web_modules/out/sys-class-messaging`) | 정상 (`main.dart.js` 200) |
| `cloud-core` | `https://cloud-core.sys.mod.bodock.753210.xyz` | `sys-cloud-core` Worker (`tools/web_modules/out/sys-cloud-core`) | 정상 (`main.dart.js` 200) |
| `files-core` | `https://files-core.sys.mod.bodock.753210.xyz` | `sys-files-core` Worker (`tools/web_modules/out/sys-files-core`) | 정상 (`main.dart.js` 200) |
| `neis` | `https://neis.sys.mod.bodock.753210.xyz` | `sys-neis` Worker (`tools/web_modules/out/sys-neis`) | 정상 (`main.dart.js` 200) |
| `oobe` | `https://oobe.sys.mod.bodock.753210.xyz` | `sys-oobe` Worker (신규 예정, 미배포 시 커널 폴백) | **배포 예정** (폴백 내장) |
| `office-overlay` | `https://office-overlay.sys.mod.bodock.753210.xyz` | `sys-office-overlay` Worker (`tools/web_modules/out/sys-office-overlay`) | 정상 (`main.dart.js` 200) |
| `pdf-viewer` | `https://pdf-viewer.sys.mod.bodock.753210.xyz` | `sys-pdf-viewer` Worker (`tools/web_modules/out/sys-pdf-viewer`) | 정상 (`main.dart.js` 200) |
| `pen-tools` | `https://pen-tools.sys.mod.bodock.753210.xyz` | `sys-pen-tools` Worker (`tools/web_modules/out/sys-pen-tools`) | 정상 (`main.dart.js` 200) |
| `scheduler` | `https://scheduler.sys.mod.bodock.753210.xyz` | `sys-scheduler` Worker (`tools/web_modules/out/sys-scheduler`) | 정상 (`main.dart.js` 200) |
| `school` | `https://school.sys.mod.bodock.753210.xyz` | `sys-school` Worker (`tools/web_modules/out/sys-school`) | 정상 (`main.dart.js` 200) |
| `store` | `https://store.sys.mod.bodock.753210.xyz` | `sys-store` Worker (`store.753210.xyz` 별도 배포 중) | **DNS 레코드 필요** (NXDOMAIN) |
| `tbp-viewer` | `https://tbp-viewer.sys.mod.bodock.753210.xyz` | `sys-tbp-viewer` Worker (`tools/web_modules/out/sys-tbp-viewer`) | 정상 (`main.dart.js` 200) |
| `timetable` | `https://timetable.sys.mod.bodock.753210.xyz` | `sys-timetable` Worker (`tools/web_modules/out/sys-timetable`) | 정상 (`main.dart.js` 200) |
| `webview` | `https://webview.sys.mod.bodock.753210.xyz` | `sys-webview` Worker (`tools/web_modules/out/sys-webview`) | 정상 (`main.dart.js` 200) |

### 운영 절차 (`bodock-sysmod-host`)
1. 개별 모듈 빌드: `tools/web_modules/build_web_module.sh sys <id>`
2. 배포: `tools/deploy_0400.sh --execute` (13종 병렬 배포 + `sys-store` 별도 배포)
3. 통합 와일드카드 Worker(`bodock-sysmod-host`)로 전환 시 `tools/cf_sites/sysmod_host/src/index.js` 라우터 및 에셋을 추가하면 `deploy-web.yml`(`CLOUDFLARE_API_TOKEN` 설정 시)이 자동 배포합니다.
