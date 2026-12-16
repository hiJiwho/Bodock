# 01:00 배포 체크리스트

## 사전 확인 (이미 완료)
- [x] `Bodock/tools/web_modules/bodock_root_web/` 생성 (`package:bodock_root/bridge.dart` 웹 호환 심)
- [x] `build_web_module.sh` 수정: `wrangler.toml`을 Workers Static Assets (`[assets] directory = "."`, `main` 없음)로 생성, `.assetsignore`로 `canvaskit/` 등 제외 (~40MB → ~3.8MB)
- [x] `first-*` 26종(`pendock` 포함) `out/first-*` 빌드 및 `wrangler.toml`/`.assetsignore` 패치 완료
- [x] `sys-*` 14종 스캐폴드 갱신 및 `sys-pdf-viewer` 웹 빌드 검증 완료
- [x] `.firebaserc`를 `bodock` 프로젝트 기준으로 정리 (`bodock`, `bdo`, `codock`, `codock-edit`, `bodock-login`, `bodock-shell` 타깃 매핑)
- [x] `tools/cf_sites/bodock_fast/wrangler.toml` 도메인을 `fast.bodock.753210.xyz`로 통일 (`bdo.753210.xyz` 불필요)

## 01:00 실행 순서
1. Dry-run 확인:
   ```bash
   ./Bodock/tools/deploy_0100.sh --dry-run
   ```
2. 실제 배포 실행:
   ```bash
   ./Bodock/tools/deploy_0100.sh --execute
   ```

## 배포 후 검증
- [ ] `https://bodock-mod-first-calculator.workers.dev` 및 `pendock`, `video`에서 `bodock-cloud-auth`가 아닌 실제 모듈 UI 렌더링 확인
- [ ] `https://bodock-mod-sys-pdf-viewer.workers.dev` 등 `sys-*` 14종 200 응답 확인
- [ ] `https://bdo.web.app` → `https://fast.bodock.753210.xyz` 301 리다이렉트 확인
- [ ] `https://bodock.web.app` → `https://bodock.753210.xyz` 301 리다이렉트 확인
- [ ] `https://codock.web.app` 200 응답 확인
- [ ] `https://login.bodock.753210.xyz` 200 응답 및 로그인 플로우 확인
