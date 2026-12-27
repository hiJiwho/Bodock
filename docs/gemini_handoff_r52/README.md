# Gemini 인수인계 — 2026-12-27 (보독 워크플로/0.9.8 + bodock-sdk 공개)

이 브랜치(`gemini-handoff/r52`)는 **Gemini(GitHub 권한 보유)** 가 처리할 작업의 입력 파일을 담은 임시 인수인계 브랜치입니다.
대상 리포지토리: `hiJiwho/Bodock` (기본 브랜치 `main`, 기준 커밋 `cc53a45783b1895e9171f7ce41facadb4f76fd29` = R50 머지) · 새 리포 `hiJiwho/bodock-sdk`.

Pickle GitHub App 토큰에는 `Workflows`·`Administration` 권한이 없어 아래 두 작업을 줄1에서 직접 push할 수 없습니다.
Gemini 쪽 GitHub 권한으로 진행해 주세요. **실패/오류 시 즉시 변경을 되돌리고 실제 오류 메시지를 그대로 보고**해 주세요.

---

## 작업 1 — `hiJiwho/Bodock` 워크플로 + v0.9.8 범프 (CI 그린 필수, 한 PR 권장)

대상 파일:
- `.github/workflows/build.yml`
- `.github/workflows/deploy-web.yml`
- 비-워크플로 범프 파일들(아래 패치 참고)

준비 파일(이 브랜치):
- `docs/gemini_handoff_r52/bodock_linux_workflow_patch_2026-12-27.patch` — `build.yml`에 **`build-linux` 데스크톱 잡(add, ubuntu-latest, Xvfb 스모크)** + Linux 릴리스 자산 게시 추가. 현재 `main`에서 `git apply --check` 통과 확인 됨(2026-12-27).
- `docs/gemini_handoff_r52/bodock_0.9.8_bump_A_prepared_2026-12-27.patch` — 비-워크플로 0.9.7→0.9.8 범프(pubspec·버전 상수·version.json·테스트 갱신). 현재 `main`에서 `git apply --check` 통과 확인 됨.
- `docs/gemini_handoff_r52/bodock_0.9.8_bump_prep_2026-12-27.md` — 0.9.8 범프 체크리스트(§A 비-워크플로 / §B 워크플로 9곳).

### 1.1 리눅스 빌드 + v0.9.8 + 가드 + Z1 정리 (한 PR)
1. `main`에서 새 브랜치(예: `chore/r52-workflows-linux-098`) 생성.
2. 위 패치 2개를 `git apply` (리눅스 패치 먼저 → 범프 패치).
3. **`.github/workflows/build.yml` 추가 수정 (§B)**:
   - 남은 `v0.9.7` 문자열 9곳(리눅스 패치 적용 후 줄 번호 이동 — `v0.9.7` 검색으로 찾기)을 `v0.9.8`로 일괄 변경:
     - `"version": "v0.9.7"`(release-manifest.json), `RELEASE_TAG: v0.9.7`, `RELEASE_TITLE`/`RELEASE_NOTES`(v 태그 릴리스 2곳 + Latest 4곳), `echo "... (keeping v0.9.7 as Latest)"`.
   - 릴리스 노트/제목에 Linux 자산 문구가 이미 리눅스 패치에 포함돼 있으니 함께 확인.
   - **`publish-latest-release` 잡의 `if` 가드에 macOS(그리고 Linux) 성공 조건 추가**:
     현재 `if:`에 `needs.build-macos.result == 'success'`(리눅스 잡 추가 후 `needs.build-linux.result == 'success'`도)가 없어 macOS 러너 큐 취소 시에도 Latest가 갱신됨.
     `needs:` 목록에 `build-linux`가 리눅스 패치로 추가됐는지 확인하고 `if:` 조건에도 `needs.build-macos.result == 'success'`(+ Linux 잡이 있다면 `needs.build-linux.result == 'success'`)를 추가.
4. **`.github/workflows/deploy-web.yml` Z1 정리**:
   - 삭제된 `apps/bodock_teacher_web`·`hosting/boteach` 참조 제거(트리거 `paths`, 스텝 `working-directory: Bodock/apps/bodock_teacher_web`, 아티팩트 경로 `Bodock/apps/bodock_teacher_web/build/web`, `Bodock/hosting/boteach`).
   - **라이브 배포 스텝(`--project jiwhosboardest`, `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST`)은 새로 열지 말고 그대로 유지**(시크릿 미설정 시 skip 로직 유지). 대상 타깃 목록에서 `hosting:boteach`/`bodock-teacher` 참조 정리도 같은 선에서(실패 원인인 삭제 경로 참조만 정리).
   - 워크플로가 다시 깨지지 않도록 YAML 문법 확인.
5. PR 생성 → **PR CI 5/5(리눅스 잡이 PR 트리거에도 도는 구성이면 6개) SUCCESS 확인** → squash merge → main CI(publish-latest-release 포함) success 확인.
   - CI 실패 시: 원인 로그 확인 후 최소 수정으로 재시도. 해결 불가/권한 거부면 PR을 닫거나 변경을 되돌리고 실제 오류 메시지 보고.

### 1.2 완료 후 확인
- `release-manifest.json`의 `version`=`v0.9.8`·`commit`=머지 SHA·Linux 자산 포함 여부.
- `hiJiwho/Bodock-releases`·`hiJiwho/Bodock`의 `v0.9.8` release가 Latest.

---

## 작업 2 — `hiJiwho/bodock-sdk` 공개 리포 + GitHub Pages(`sdk.bodock.753210.xyz`)

준비 파일(이 브랜치):
- `docs/gemini_handoff_r52/bodock-sdk/` — 공개할 SDK v2.0.0 소스 14개 파일(시크릿 스캔 0건 확인됨; `LICENSE` MIT, `README.md`, `bodock-sdk.js/.mjs/.d.ts`, `bodock-cli.mjs`, `package.json`, `templates/`).
- `docs/gemini_handoff_r52/sdk-pages/CNAME` — 내용 `sdk.bodock.753210.xyz` (GitHub Pages 커스텀 도메인용).
- `docs/gemini_handoff_r52/sdk-pages/index.html` — 정적 소개(랜딩) 페이지만 보여줌(자동 다운로드 없음). 복사 가능한 URL·코독에 붙이는 방법·외부 개발 안내 포함.
- `docs/gemini_handoff_r52/sdk-pages/manifest.json` · `bodock-sdk.zip` · `bodock-sdk.js`/`.mjs`/`.d.ts` · `bodock-cli.mjs` — 코독에 SDK 링크를 넣었을 때만 받아가는 실제 SDK 엔드포인트(루트 접속은 소개 페이지만). 저장소 루트에 함께 두면 `https://sdk.bodock.753210.xyz/manifest.json`, `/bodock-sdk.zip` 등으로 서빙됨.
- `docs/gemini_handoff_r52/bodock_sdk_publish_prep_2026-12-27.md`, `bodock_sdk_urls_for_slot2_2026-12-27.md` — 게시 준비·URL 문서.

### 규격 메모 (2026-12-27 08:58 KST 사용자 확정)
- `sdk.bodock.753210.xyz`의 최종 패키지 규격(manifest·번들·블록/출력물 정의)은 **코독 공식 SDK 규격 확정본에 맞춰 재정렬 예정**이다. 현재 `sdk-pages/`의 `manifest.json`·구조는 잠정(v2.0.0 번들 기준)이며, 코독 SDK 규격·샘플 확정 후 맞춰 갱신한다.
- 차기 공식 SDK 후보: micro:bit · Spike Prime · Arduino.

### 2.1 단계
1. 공개 리포 **`hiJiwho/bodock-sdk`** 생성 (public, 기본 브랜치 `main`, MIT). 설명 예: `Bodock Third-Party Module SDK & CLI (bodock-sdk v2.0.0) — HTML5/web module authoring, validation, packaging (.web.BDM) for Bodock Launcher`.
2. 리포 루트에 `docs/gemini_handoff_r52/bodock-sdk/*` 내용 + `docs/gemini_handoff_r52/sdk-pages/CNAME` + `docs/gemini_handoff_r52/sdk-pages/index.html` 을 push.
   - `CNAME` 파일 내용은 정확히 `sdk.bodock.753210.xyz` (한 줄).
   - 시크릿이 새로 들어가지 않았는지 push 전 값 점검(토큰/키/이메일 0건).
3. **GitHub Pages 설정**: Settings → Pages → Source = `Deploy from a branch`, Branch = `main` / `/ (root)`, Custom domain = `sdk.bodock.753210.xyz` (또는 `CNAME` 파일로 자동 인식), Enforce HTTPS 켜기.
4. Release: 태그 `v2.0.0` + `latest` 태그에 `bodock-sdk.zip` 자산 업로드(로컬 준비 zip은 `/workspace/evidence/bodock-sdk_v2.0.0_2026-12-27.zip`, 35,542 B — 필요 시 리포 파일들로 zip 재생성 가능).
   - URL 형식: `https://github.com/hiJiwho/bodock-sdk/releases/latest/download/bodock-sdk.zip`, `.../releases/download/v2.0.0/bodock-sdk.zip`.
5. GitHub Pages 커스텀 도메인 검증: `https://sdk.bodock.753210.xyz/` 및 `https://sdk.bodock.753210.xyz/bodock-sdk.js` 200 응답 확인.
   - **DNS**: Cloudflare `753210.xyz` 존에 `CNAME sdk.bodock → hiJiwho.github.io` 레코드가 아직 없으면 Pages 도메인 검증이 실패할 수 있음 — 이 경우 **성공한 것까지만 보고하고 DNS 레코드 추가가 필요하다는 점을 명시**(임의로 Cloudflare 로그인 시도 금지).

---

## 보고 형식 (Gemini → 사용자)
- 작업 1: PR 링크 · CI 결과(잡별) · 머지 SHA · release-manifest version/commit/Linux 자산 확인 · 실패 시 실제 오류 메시지.
- 작업 2: 새 리포 URL · push 커밋 SHA · Pages 설정 상태 · Release 태그/자산 URL · `sdk.bodock.753210.xyz` 응답(또는 DNS 레코드 필요 여부) · 시크릿 스캔 0건 확인.

### 절대 금지
- `jiwhosboardest` 라이브 배포를 새로 실행하지 말 것(워크플로 파일 정리만).
- 기존 `Bo-dock` 기능 식별자(`Bo-dock.exe`, `InstallDir='Bo-dock'`, `Runner.rc ProductName="Bo-dock"`, `BoDockInstaller.cs`, `BoDockMacInstaller.swift`) 변경 금지.
- `firebase.json`·`.firebaserc`·`firebase.bodock-os.json`·`apps/bodock_tools/**` 수정 금지.
- 실패한 변경을 남긴 채 넘기지 말 것 — 되돌리거나 초안(draft)으로 두고 보고.
