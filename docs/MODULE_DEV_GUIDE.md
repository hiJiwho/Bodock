# Bo-dock 모듈 개발 가이드

Bo-dock은 3계층 마이크로커널 구조로 동작합니다.
- **Layer 1A · 시스템 모듈 (`Bodock-sysmod`)**: `@hiJiwho` 전용 관리. `second-layer`(웹뷰 호스트) 포함 모든 Bo-dock 설치 시 자동 탑재되며 스토어에는 노출되지 않습니다.
- **Layer 1B · 퍼스트파티 모듈 (`Bodock-firstmod`, RFW + JS)**: `@hiJiwho` 전용 관리. 네이티브 60fps RFW 위젯·앱이며 스토어에서 필수 설치됩니다.
- **Layer 2 · 세컨드파티 모듈 (`Bodock-store` PR 제출)**: **누구나 PR로 제출 가능!** HTML 앱 또는 URL 기반(NW.js 스타일) 웹 앱으로 제작합니다.

## 1. 세컨드파티 모듈 만들기 (누구나 PR 가능)

### 방식 A: HTML 앱 모듈
`Bodock-store` 저장소를 Fork하고 `modules/<모듈-id>/` 폴더에 아래 두 파일을 넣습니다.

`modules/my-timer/manifest.json`:
```json
{
  "id": "my-timer",
  "name": "집중 타이머",
  "version": "1.0.0",
  "layer": "secondmod",
  "category": "tools",
  "description": "수업 집중용 미니 타이머",
  "entry": "index.html",
  "permissions": []
}
```
그리고 같은 폴더에 `index.html`을 넣고 PR을 생성합니다.

### 방식 B: URL 기반(NW.js 스타일) 웹사이트 앱
HTML 파일 없이 **`manifest.json` 하나만** 올려 웹사이트를 Bo-dock 모듈처럼 띄울 수 있습니다.

`modules/my-web-tool/manifest.json`:
```json
{
  "id": "my-web-tool",
  "name": "내 수업 웹도구",
  "version": "1.0.0",
  "layer": "secondmod",
  "category": "web",
  "description": "웹사이트 URL만으로 실행되는 모듈",
  "url": "https://example.com",
  "permissions": []
}
```

## 2. 자동 심사 및 머지 규칙 (`store-pr-bot`)
1. `modules/<id>/manifest.json` 존재 여부, 폴더명과 `id` 일치, `"layer": "secondmod"` 여부를 자동 검증합니다.
2. **시스템 API 권한 없음 (`"permissions": []` 또는 `["storage"]`)**: 봇이 즉시 검증 통과 후 **자동 머지** → GitHub Pages 스토어에 자동 반영됩니다.
3. **시스템 API 요청 (`sys.auth`, `sys.rtdb`, `sys.drive`, `sys.os`, `sys.net` 등)**: `needs-maintainer-review` 라벨이 자동 부착되며 `@hiJiwho` 수동 검수 후 머지됩니다.

## 3. `bodock-cli` 개발 도구 사용법
```bash
# 새 모듈 스캐폴딩
node tools/bodock_cli/bin/bodock.js init my-module --type=secondmod

# 로컬 개발 서버 실행
node tools/bodock_cli/bin/bodock.js dev ./my-module --port=8787
```

## 4. 모듈(`.BDM`)을 독립 Windows 앱으로 패키징하기
CI에서 내려받은 `bodock-standalone-windows.zip`과 `.BDM` 파일을 결합해 더블 클릭만으로 실행되는 독립 Windows 앱 폴더/ZIP을 생성할 수 있습니다.
```powershell
pwsh tools/pack_standalone_app.ps1 `
  -BdmPath .\my-module.web.BDM `
  -StandaloneZip .\bodock-standalone-windows.zip `
  -OutputDir .\dist\my-module-standalone `
  -Title "내 모듈" `
  -OutputZip .\dist\my-module-standalone-windows.zip
```
자세한 CLI 플래그 및 `standalone_bundle.json` 자동 탐색 규칙은 `apps/bodock_standalone/README.md`를 참고하세요.
