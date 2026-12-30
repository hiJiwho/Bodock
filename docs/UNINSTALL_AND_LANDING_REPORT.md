# Bodock 언인스톨러 구현 · 소개 페이지 전면 리뉴얼 · Jamo 301 리다이렉트 보고서

- 기준 시각: 2026-12-28 15:12 KST
- Bodock 기준 커밋: `ff98d93f3ec0` (`feat/installer-live-progress`) → 신규 브랜치 `feat/installer-uninstall-and-landing`
- jamomaker 기준 커밋: `9b75019eb01a` (`main`) → 신규 브랜치 `feat/jamo-301-redirect`

---

## 1. 실측 URL 상태 표 (VM `curl -I` 검증, 2026-12-28 15:13 KST)

| URL | HTTP 상태 | 비고 및 랜딩 반영 여부 |
| :--- | :---: | :--- |
| `https://bodock.753210.xyz/` | `200` | 구버전 랜딩(`last-modified: Tue, 22 Dec 2026`) → 본 작업에서 전면 리뉴얼 |
| `https://fast.bodock.753210.xyz/` | `200` | Flutter 웹 런처 정상 (`/version.json` `200`) → 새 랜딩 유지 |
| `https://codock.753210.xyz/` | `200` | Codock Studio 정상 → 새 랜딩 링크 유지 |
| `https://edit.codock.753210.xyz/` | `200` | `codock.753210.xyz`와 동일 ETag 구 별칭 → 새 랜딩에서 제거 |
| `https://store.bodock.753210.xyz/` | `200` | GitHub Pages 모듈 스토어 정상 → 새 랜딩 링크 (`hijiwho.github.io/Bodock-store` 제거) |
| `https://install.753210.xyz/` | `200` | 통합 인스톨러 정상 → 새 랜딩 링크 (`?tab=uninstall` 제거 탭 안내 포함) |
| `https://sdks.codock.753210.xyz/` | `503` | TLS/호스팅 장애 → **링크 제거**, "SDK 허브 (준비 중)" 텍스트 배지로 표기 |
| `https://jamo.web.app/` | `200` | 현재 서비스 중 → 새 랜딩에 `jamo.753210.xyz 이전 예정` 안내와 함께 링크 |
| `https://jamo.753210.xyz/` | DNS NXDOMAIN | `curl (6) Could not resolve host` → `jamomaker`에서 멀티사이트 301 및 도메인 복구 가이드 작성 |
| `https://github.com/hiJiwho/Bodock-releases/releases/latest/download/BoDock-Install.exe` | `302` | `v0.9.8/BoDock-Install.exe` 리다이렉트 정상 → Track B 다운로드 링크 유지 |

---

## 2. 아키텍처 및 주요 설계 요약

### A. Windows 언인스톨러 CLI (`hosting/install/uninstall.ps1`)
- PowerShell 5.1 호환, `Set-StrictMode -Version Latest`, 순수 7비트 ASCII(한국어 Windows CP949 인코딩 안전), 관리자 권한 불필요.
- 대상: `%LOCALAPPDATA%\Programs\Bo-dock`, `%LOCALAPPDATA%\Programs\Codock Studio`, 바탕화면·시작 메뉴 `.lnk`, `HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*`(Bo-dock/Codock 항목), `%LOCALAPPDATA%\Bo-dock-Installer`.
- 프로세스 안전 종료: 대상 설치 폴더 하위에서 실행 중인 프로세스(`launcher3_app`, `Bo-dock`, `bodock`, `bodock_class`, `bodock_cef_helper`, `Codock Studio`, `Codock`, `codock`)만 `CloseMainWindow` → 대기 → `Stop-Process -Force`.
- 옵션: `-App bodock|codock|all`, `-PurgeData`(기본 해제 = 사용자 데이터 보존), `-DryRun`(수정·종료 없이 경로·크기 출력), `-Yes`, `-Json`. 대화형 TTY일 때만 확인 프롬프트.
- **사용자 데이터 경로 코드 근거**:
  - 확인됨(코드 근거 있음): `%LOCALAPPDATA%\Bodock` (`remote_wallpaper_service.dart:424`, `desktop_system_apps_service.dart:189`), `%LOCALAPPDATA%\Bo-dock-Installer` (`install.ps1:65`).
  - 확인 필요(후보 경로, 존재 시에만 `-PurgeData`로 삭제): `%APPDATA%\Bo-dock`, `%APPDATA%\bodock`, `%LOCALAPPDATA%\Bo-dock`, `%APPDATA%\Codock Studio`, `%APPDATA%\codock-studio`, `%LOCALAPPDATA%\Codock Studio`.
  - 문서 폴더(`%USERPROFILE%\Documents`)는 코드 근거가 없어 자동 삭제 대상에서 제외(확인 필요).

### B. macOS/Linux 언인스톨러 CLI (`hosting/install/uninstall.sh`)
- macOS Bash 3.2+ 및 Linux 호환(`stat -f`/`stat -c` 폴백, 연관 배열 미사용), 실행 권한(`chmod +x`).
- 대상: `/Applications` 및 `~/Applications`의 `Bo-dock.app`, `Codock Studio.app`, `~/.config/bodock-installer`.
- 사용자 데이터(`--purge-data` 시에만): `~/Library/Application Support/Bodock`(코드 근거 `remote_wallpaper_service.dart:433`), `~/Library/Caches/Bodock`(코드 근거 `desktop_system_apps_service.dart:192`), `~/.cache/bodock`(코드 근거 `remote_wallpaper_service.dart:445`) 및 후보 경로.
- 테스트용 환경변수: `UNINSTALL_SH_ROOT`, `UNINSTALL_SH_HOME`, `UNINSTALL_SH_SKIP_PROCS`.

### C. 로컬 브릿지 API 확장 (`install.ps1`, `install.sh`, `docs/INSTALLERS_DEPLOY.md`)
- `POST /uninstall` 추가: `{"apps": ["bodock"] | [{"id":"bodock"}], "purgeData": false, "dryRun": false}` 허용, 기존 `Host`/`Origin`/동의 가드 동일 적용.
- `GET /progress`를 `install.ps1`에도 스레드 세이프(`[hashtable]::Synchronized` + 백그라운드 Runspace)로 구현, `install.sh`와 동일한 `{phase, appId, step, percent, message, updatedAt}` 스키마 공유 (`stopping` → `removing-shortcuts` → `removing-app` → `removing-data` → `done`).
- 기존 `/ping`, `/install`, `/apps.json` 계약 100% 유지.

### D. 웹 인스톨러 UI (`hosting/install/index.html`, `app.js`, `styles.css`, `parser.js`, `_headers`, `apps.json`)
- 상단 **"설치 | 제거"** 탭(`role="tablist"`, `role="tab"`, `role="tabpanel"`, `aria-selected`, 좌우 화살표 키보드 지원, `?tab=uninstall` 지원).
- 2단계 안전 확인 UI: ① OS별 삭제 대상 경로 미리보기 → ② "사용자 데이터까지 삭제" 기본 해제 + 확인 체크박스 + 확인 문구(`삭제`/`DELETE`) 입력 후에만 `[제거 실행]` 활성화.
- 브릿지 연결 시 `POST /uninstall` + `GET /progress` 폴링(Dry-Run 테스트 포함), 미연결 시 OS별 CLI 명령어·`--dry-run`·`--purge-data` 복사 UI 제공.
- `innerHTML` / `insertAdjacentHTML` 및 인라인 스크립트/핸들러 0건 유지.

### E. 소개 페이지 전면 리뉴얼 (`hosting/bodock/index.html`, `landing.css`, `landing.js`)
- 외부 CSS/JS 분리로 CSP 완벽 준수 및 인라인 스크립트/핸들러 0건.
- 다크/라이트 자동 감지 + 수동 토글(`localStorage` `try/catch`), `skip-link`, 시맨틱 랜드마크, `focus-visible`, `prefers-reduced-motion`.
- 히어로(`v0.9.8`), 핵심 기능, 로드맵(Windows CEF · Android CWV), 2트랙 설치, 제거 안내, SDK 가이드, 다운로드 카드, 실측 검증 링크 모음, 푸터 구성.

### F. jamomaker 301 리다이렉트 (`jamomaker` 저장소)
- `firebase.json`을 2개 타깃(`jamo-main` → `jamo-753210` 콘텐츠, `jamo-legacy` → `jamo` 사이트 `legacy_redirect/` + 301 리다이렉트)으로 분리해 단일 사이트 301 루프를 방지.
- `index.html`의 `BASE_DEPLOY_URL`에서 `jamo.web.app` 하드코딩 제거.
- `docs/JAMO_301_REDIRECT_DEPLOY.md`에 배포 순서, DNS/커스텀 도메인 복구 체크리스트, Cloudflare Worker 대안, PWA/SW 캐시 주의사항, 롤백 절차 정리.

---

## 3. 실행 검증 명령 및 결과 요약

1. JSON 유효성: `python3 -m json.tool` (양 저장소 `firebase.json`, `apps.json`, `.firebaserc.example`, `manifest.webmanifest`) → **모두 PASS**
2. Bash 구문: `bash -n hosting/install/uninstall.sh hosting/install/install.sh` → **PASS**
3. 신규 Node 테스트: `node --test hosting/install/tests/installer_uninstall.test.mjs` → **6/6 PASS**
4. 신규 Python unittest: `python3 -m unittest -v hosting/install/tests/test_uninstall_cli.py` → **5/5 PASS (1 skipped: VM에 `pwsh` 미설치)**
5. 기존 인스톨러/랜딩 회귀 테스트:
   - `node --test tools/installer_tests/test_web_installer.mjs tools/installer_tests/test_round35_deep_audit.mjs tools/installer_tests/test_round36_deep_audit.mjs tools/installer_tests/test_round37_deep_audit.mjs` → **22/22 PASS**
   - `node tools/landing_tests/test_landing_pages.mjs` → **PASS**
   - `python3 -m unittest tools/installer_tests/test_local_bridge_and_static.py` → **15/15 PASS**
6. HTML/JS 정적 보안·접근성 검사 (`lang=ko`, `viewport`, `skip-link`, `script src`만 허용, `innerHTML`/`insertAdjacentHTML` 0건, `rel="noopener noreferrer"`) → **PASS**
7. `git diff --check` (양 저장소) → **PASS**
8. PowerShell AST 파싱: VM에 `pwsh`가 설치되어 있지 않아 실행 불가(순수 7비트 ASCII 및 정적 계약 검사는 통과).

---

## 4. 남은 리스크 및 TODO

- **PowerShell 실기 검증**: VM에 `pwsh`가 없어 Windows 실기에서 `uninstall.ps1 -DryRun` 및 `install.ps1` `POST /uninstall` + `GET /progress` 동시 폴링 1회 확인 권장.
- **라이브 호스팅 배포**: `hosting/install`과 `hosting/bodock`은 Firebase Hosting 수동/CI 배포가 필요하며, `jamo.753210.xyz`는 DNS 레코드 및 Firebase 커스텀 도메인 SSL 프로비저닝 완료 후 `hosting:jamo-legacy` 301을 배포해야 함.
- **`sdks.codock.753210.xyz` 복구**: 현재 HTTP 503 / TLS 오류 상태이므로 도메인 정비 후 랜딩 링크 활성화 필요.
- **Codock Studio 사용자 데이터 경로**: Electron `userData` 경로는 Codock 저장소 설정 확인 후 필요 시 보완.
