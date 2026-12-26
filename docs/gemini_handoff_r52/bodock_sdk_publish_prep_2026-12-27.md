# hiJiwho/bodock-sdk 공개 리포 게시 준비·시크릿 스캔 보고 — 2026-12-27

## 결론
- **게시 파일 준비 완료**: `sdk/bodock-sdk`(v2.0.0, MIT 선언 · 제3자 웹 모듈 SDK+CLI) 14개 파일 → 로컬 git 커밋 `be44356` → `evidence/bodock-sdk_repo_2026-12-27.bundle`(34,656 B) · `evidence/bodock-sdk_v2.0.0_2026-12-27.zip`(35,542 B).
- **리포 생성은 차단**: GitHub App 토큰에 저장소 생성 권한이 없음.
  - `gh repo create hiJiwho/bodock-sdk --public` → `GraphQL: Resource not accessible by integration (createRepository)`
  - `POST /user/repos` → `403 Resource not accessible by integration`
  - → 사용자가 (a) Pickle GitHub App 설치 권한에 **Administration: Read and write**를 켜거나, (b) GitHub에서 `hiJiwho/bodock-sdk`(public, 빈 리포)를 직접 만든 뒤 알려주면, 저는 준비된 커밋을 push하고 Releases(latest·v2.0.0) + `bodock-sdk.zip` 자산 게시까지 진행 가능.

## 1. 공개 대상 판정 (실파일 확인)
| 후보 | 내용 | 판정 |
| --- | --- | --- |
| `sdk/bodock-sdk` (156K) | JS/TS SDK `bodock-sdk.js/.mjs/.d.ts`, CLI `bodock-cli.mjs`, `templates/`(rfw·url·web), `README.md`, `package.json` (name `bodock-sdk`, version 2.0.0, license MIT) | ✅ **공개 대상** — README가 제3자 개발자용("Bodock Store PR 제출" 안내)이며 `hosting/bodock/sdk`와 미러 검증됨(R39 테스트). |
| `packages/bodock_module_sdk` (104K) | Dart SDK `bodock_module_sdk.dart`(2,250줄) + test — pubspec 설명 "**Internal** Dart SDK for Bodock System (*.sys.BDM) and First-Party (*.flutter.BDM) modules", `publish_to: none` | ❌ 제외(내부 전용으로 명시됨). `secret` 파라미터는 TOTP/HMAC 함수 인자, 테스트의 `JBSWY3DPEHPK3PXP`는 공개 RFC 6238 테스트 벡터(실제 비밀 아님). |
| `hosting/bodock/sdk/` | `sdk/bodock-sdk` 미러 + `bodock-sdk-v1.0.0.zip`(구버전) | 참고용(공개 대상 아님) |

## 2. 시크릿 스캔 결과 (게시 전 필수)
- 스캔 대상: `sdk/bodock-sdk/**` 14개 파일 + `hosting/bodock/sdk/bodock-sdk-v1.0.0.zip` 내부 9개 파일.
- 패턴: `AKIA`, `AIza`, `ghp_`, `github_pat_`, `xox[baprs]-`, `-----BEGIN … PRIVATE KEY`, `client_secret`, `private_key`, `password[:=]`, `bearer`, `authorization`, 이메일/개인 식별자(`hi.project2024`, `@gmail`, `jiwho@`, `166983284`), API key/토큰 류.
- **결과: 0건** (실제 시크릿·토큰·키·개인정보 없음). 매치된 것은 전부 코드 로직(`token = argv[i]` CLI 인자 파싱, `parsed.password` URL 검증, `password` 인자 없음) 및 공개 URL(`raw.githubusercontent.com/hiJiwho/Bodock-store/main/third/...`, `bodock.753210.xyz`, 예시 `example.com`)뿐.
- `package.json`의 repository/homepage만 새 저장소(`github.com/hiJiwho/bodock-sdk`)로 갱신, `LICENSE`(MIT, "Copyright (c) 2026 Bodock Project") 추가, README 상단에 GitHub 고정 URL 표·사용 예시 추가(원문 유지).

## 3. 준비한 저장소 내용 (`be44356`, main)
```
LICENSE
README.md            (원문 + GitHub URL 표/사용 예시/라이선스 절 추가, 6,022 B)
bodock-cli.mjs       (40,007 B)
bodock-sdk.d.ts      (10,137 B)
bodock-sdk.js        (31,306 B)
bodock-sdk.mjs       (760 B)
package.json         (995 B — repository https://github.com/hiJiwho/bodock-sdk.git, homepage, license MIT)
templates/rfw-module/{manifest.json,main.rfwtxt,logic.js}
templates/url-module/manifest.json
templates/web-module/{index.html,manifest.json,widget.html}
```

## 4. 리포 생성 후 남은 작업 (권한 확보 시)
1. `git push` (bundle 또는 로컬 리포 `work_r47/bodock_sdk_repo`) → main.
2. Release `v2.0.0` + `latest` 태그에 `bodock-sdk.zip` 자산 업로드 → `https://github.com/hiJiwho/bodock-sdk/releases/latest/download/bodock-sdk.zip`.
3. 선택: 리포 description = "Bodock Third-Party Module SDK & CLI (bodock-sdk v2.0.0) — HTML5/web module authoring, validation, packaging (.web.BDM) for Bodock Launcher".
4. 참고 — 슬롯 2용 URL/예시 문서: `evidence/bodock_sdk_urls_for_slot2_2026-12-27.md`.
